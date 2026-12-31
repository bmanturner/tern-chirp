--!strict
-- Turns a reading (Jev's judgement of the turn) into a short robot phrase.
-- The agent's own words become babble: one beep per word, its vowels shaping
-- the tone and its first consonant the attack. Two parts follow the meaning:
-- the report (what happened, in the mood's intonation) and, when the agent
-- wants something, the request (always ending high). A gesture such as a
-- whistle or a gasp comments on it. The same message always sounds the same.
--
-- Astromech mode (the default) sings the same two parts as a droid: pure tones
-- high up, each word a beep, a swoop or a burble.

local synth = require("./synth")

local M = {}

export type Reading = {
	-- Top mood and the whole distribution over MOODS.
	mood: string,
	moods: { [string]: number },
	-- Top voice and the whole distribution over VOICES.
	voice: string,
	voices: { [string]: number },
	-- Expected scores mapped to 0..1.
	pitch: number,
	rate: number,
	energy: number,
	-- What the message wants from the user, and the distribution over REQUESTS.
	request: string,
	requests: { [string]: number },
	-- Probability the message wants something: 1 - requests.none.
	asks: number,
	-- A sound effect (or "none") and the distribution over GESTURES.
	gesture: string,
	gestures: { [string]: number },
	-- How sure the mood judgement was, 0..1; low confidence wobbles the voice.
	confidence: number,
	-- "jev" or "local" (no key or the API failed), and the model that judged.
	source: string,
	model: string?,
}

M.MOODS = { "curious", "eager", "proud", "excited", "calm", "worried", "sheepish" }
M.VOICES = { "chirp", "blip", "bubble", "robot", "chatter", "whisper" }
M.REQUESTS = { "none", "answer", "approval", "help" }
M.GESTURES = { "none", "whistle", "giggle", "hum", "gasp", "stutter", "scream" }

-- How Chirp sings: babbled words, or an astromech droid.
export type Style = "babble" | "astromech"

-- Intonation across the report: start and end in semitones, arc, and the
-- glide of each syllable.
local CONTOUR: { [string]: { number } } = {
	curious = { 0, 5, 1, 2 }, -- rises
	eager = { 0, 4, 2, 3 }, -- quick lifts
	proud = { 0, 2, 5, 1 }, -- arc: "ta-da"
	excited = { 0, 9, 4, 4 }, -- leaps
	calm = { 0, -3, 1, -1 }, -- settles
	worried = { 2, -6, -1, -3 }, -- droops
	sheepish = { 3, -8, 2, -2 }, -- up, then slides away
}

-- Intonation of the request; every one ends high.
local ASK: { [string]: { number } } = {
	answer = { 0, 7, 1, 4 }, -- "hm?"
	approval = { 2, 9, 0, 4 }, -- "go?"
	help = { -3, 5, -2, 2 }, -- dips, then pleads
}

-- Babble for a request with no question in the text.
local ASK_WORDS: { [string]: { string } } = {
	answer = { "hm" },
	approval = { "okay" },
	help = { "uh", "oh" },
}

-- Gestures that open the phrase; the rest comment after the report.
local LEADING: { [string]: boolean } = { gasp = true, stutter = true, scream = true }

-- A gesture at least this likely is played.
M.GESTURE = 0.3
-- A second mood at least this likely bends the end of the report toward it.
M.MIXED = 0.25
-- Words of the report to sing, at most.
M.REPORT_WORDS = 5

-- Formants (F1, F2) per vowel letter.
local VOWELS: { [string]: { number } } = {
	a = { 800, 1250 },
	e = { 500, 1850 },
	i = { 320, 2300 },
	o = { 520, 900 },
	u = { 350, 800 },
	y = { 320, 2300 },
}

-- How much the consonants show in each voice.
local CONSONANT: { [string]: number } = { chirp = 0, blip = 0.5, bubble = 0, robot = 0.7, chatter = 0.5, whisper = 1 }

-- Pentatonic steps around the line that each word picks from.
local STEPS = { -4, -2, 0, 3, 5 }
-- Vibrato in semitones, and unevenness of the gaps between words (0..1).
local LILT = 0.08
local SWING = 0.15

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function hash(s: string): number
	local h = 5381
	for i = 1, #s do
		h = (h * 33 + string.byte(s, i)) % 4294967296
	end
	return h
end

local function rng(seed: number): () -> number
	local x = bit32.bor(seed % 4294967296, 1)
	return function(): number
		x = bit32.bxor(x, bit32.lshift(x, 13))
		x = bit32.bxor(x, bit32.rshift(x, 17))
		x = bit32.bxor(x, bit32.lshift(x, 5))
		return x / 4294967296
	end
end

local function sentences(text: string): { string }
	local clean = string.gsub(text, "```.-```", " ")
	clean = string.gsub(clean, "`[^`]*`", " ")
	clean = string.gsub(clean, "%b()", " ")
	clean = string.gsub(clean, "[%*_#>%[%]|~]", " ")
	local out = {}
	for s in string.gmatch(clean .. ".", "([^%.!%?\n]+[%.!%?\n])") do
		if string.find(s, "%a%a") then
			table.insert(out, s)
		end
	end
	return out
end

local function words(sentence: string?): { string }
	local out = {}
	if sentence then
		for w in string.gmatch(sentence, "%a[%w']*") do
			table.insert(out, string.lower(w))
		end
	end
	return out
end

-- The words of the report (the first statement) and of the request (the
-- last question). Either may be empty.
function M.parts(text: string): ({ string }, { string })
	local list = sentences(text)
	local question = nil
	for i = #list, 1, -1 do
		if string.sub(list[i], -1) == "?" then
			question = i
			break
		end
	end
	local report = nil
	for i, s in list do
		if string.sub(s, -1) ~= "?" then
			report = i
			break
		end
	end
	return words(report and list[report]), words(question and list[question])
end

-- At most `cap` words, spread evenly and keeping the first and last.
local function pick(list: { string }, cap: number): { string }
	if #list <= cap then
		return list
	end
	if cap == 1 then
		return { list[#list] }
	end
	local out = {}
	for i = 1, cap do
		table.insert(out, list[math.floor(1 + (i - 1) * (#list - 1) / (cap - 1) + 0.5)])
	end
	return out
end

-- The gesture to play: Jev's, when it is likely enough.
function M.gesture(r: Reading): string
	return if r.gesture ~= "none" and (r.gestures[r.gesture] or 0) >= M.GESTURE then r.gesture else "none"
end

-- One sung syllable: pitch f0 to f1, vowel v0 to v1, in a voice's timbre.
local function syllable(voice: string, f0: number, f1: number, d: number, v0: { number }, v1: { number }, rand: () -> number): synth.Note
	local formant = { v0[1], v0[2], v1[1], v1[2] }
	if voice == "blip" then
		return {
			t = 0, d = d * 0.85, f0 = f0, f1 = f1, wave = "square", amp = 0.9,
			attack = 0.003, curve = 1.5, formant = formant,
		}
	elseif voice == "bubble" then
		return { t = 0, d = d, f0 = f0 * 1.15, f1 = f1 * 0.85, wave = "sine", amp = 0.8, attack = 0.006, curve = 1.1 }
	elseif voice == "robot" then
		return {
			t = 0, d = d, f0 = f0, f1 = f1, wave = "saw", amp = 1.0, attack = 0.004, curve = 0.9,
			ring_hz = 50 + 30 * rand(), formant = formant,
		}
	elseif voice == "chatter" then
		return {
			t = 0, d = d * 0.8, f0 = f0, f1 = f1, wave = "tri", amp = 0.8, attack = 0.004, curve = 1.2,
			trill = 1.12 + 0.06 * rand(), trill_hz = 22 + 8 * rand(),
		}
	elseif voice == "whisper" then
		return { t = 0, d = d * 1.1, f0 = f0 * 2, f1 = f1 * 2, wave = "noise", amp = 0.9, attack = 0.015, curve = 1.4 }
	end
	-- chirp: a bird-like FM tweet; open vowels brighten it
	return {
		t = 0, d = d, f0 = f0, f1 = f1 * 1.06, wave = "fm", amp = 0.85,
		attack = 0.004, curve = 1.3, fm_ratio = 2, fm_index = 1.1 * v0[1] / 600,
	}
end

-- A gesture's notes from time t around base pitch b; returns them and their end.
local function motif(kind: string, t: number, b: number): ({ synth.Note }, number)
	if kind == "whistle" then
		return {
			{ t = t, d = 0.13, f0 = b * 2, f1 = b * 3.6, wave = "sine", amp = 0.6, attack = 0.02, curve = 0.8, bend = 1 },
			{ t = t + 0.17, d = 0.24, f0 = b * 2.4, f1 = b * 1.6, wave = "sine", amp = 0.6, attack = 0.02, curve = 1.0, bend = 3 },
		}, t + 0.41
	elseif kind == "giggle" then
		local notes = {}
		for i, step in { 0, 3, 5, 8 } do
			local f = b * 1.6 * 2 ^ (step / 12)
			table.insert(notes, {
				t = t + (i - 1) * 0.07, d = 0.05, f0 = f, f1 = f * 1.1, wave = "fm" :: synth.Wave, amp = 0.55,
				attack = 0.003, curve = 1.6, fm_ratio = 2, fm_index = 0.8,
			})
		end
		return notes, t + 0.26
	elseif kind == "hum" then
		return {
			{
				t = t, d = 0.34, f0 = b * 0.75, f1 = b * 0.8, wave = "tri", amp = 0.8, attack = 0.05, curve = 0.9,
				bend = 1, vib = 0.25, vib_hz = 4.5, formant = { 350, 800, 350, 800 },
			},
		}, t + 0.34
	elseif kind == "gasp" then
		return {
			{ t = t, d = 0.1, f0 = 900, f1 = 2600, wave = "noise", amp = 0.6, attack = 0.03, curve = 0.8 },
			{ t = t + 0.08, d = 0.07, f0 = b * 2.5, f1 = b * 3, wave = "sine", amp = 0.5, attack = 0.004, curve = 1.5 },
		}, t + 0.15
	elseif kind == "stutter" then
		local notes = {}
		for _, at in { 0, 0.075, 0.13 } do
			table.insert(notes, {
				t = t + at, d = 0.035, f0 = b, f1 = b * 0.97, wave = "square" :: synth.Wave, amp = 0.6,
				attack = 0.003, curve = 1.4, formant = { 500, 1850, 500, 1850 },
			})
		end
		return notes, t + 0.165
	elseif kind == "scream" then
		return {
			{
				t = t, d = 0.5, f0 = b * 4, f1 = b * 1.1, wave = "fm", amp = 0.6, attack = 0.01, curve = 0.6,
				fm_ratio = 1, fm_index = 0.6, vib = 0.7, vib_hz = 9,
			},
		}, t + 0.5
	end
	return {}, t
end

local function contour(c: { number }, p: number): number
	return lerp(c[1], c[2], p) + c[3] * math.sin(math.pi * p)
end

local function second(dist: { [string]: number }, top: string): (string?, number)
	local best, bestp = nil, 0
	for k, v in dist do
		if k ~= top and v > bestp then
			best, bestp = k, v
		end
	end
	return best, bestp
end

-- Astromech mode -----------------------------------------------------------

-- Highest pitch the droid sings, and the low-pass that keeps its whistles bright.
M.DROID_TOP = 4800
local DROID_SOFTEN_HZ = 9000
-- How much the droid exaggerates the mood's intonation.
local DROID_SPAN = 1.3

-- The droid timbre each of Jev's voices picks: oscillator, FM grit,
-- loudness, an extra glide on every beep in semitones (chirp whistles up,
-- bubble bloops down), whether every word burbles, and a pace factor.
type DroidTone = { wave: synth.Wave, fm_index: number, amp: number, slide: number, burble: boolean, pace: number }
local DROID_TONE: { [string]: DroidTone } = {
	chirp = { wave = "sine", fm_index = 0, amp = 0.8, slide = 3, burble = false, pace = 1 },
	blip = { wave = "tri", fm_index = 0, amp = 0.8, slide = 0, burble = false, pace = 0.9 },
	bubble = { wave = "sine", fm_index = 0, amp = 0.8, slide = -4, burble = false, pace = 1 },
	robot = { wave = "fm", fm_index = 0.7, amp = 0.75, slide = 0, burble = false, pace = 1 },
	chatter = { wave = "sine", fm_index = 0, amp = 0.75, slide = 0, burble = true, pace = 0.9 },
	whisper = { wave = "tri", fm_index = 0, amp = 0.55, slide = -2, burble = false, pace = 1.25 },
}

-- One droid tone, clamped to the droid's range.
local function droid(tone: DroidTone, t: number, d: number, f0: number, f1: number): synth.Note
	return {
		t = t, d = d, f0 = math.clamp(f0, 200, M.DROID_TOP), f1 = math.clamp(f1, 200, M.DROID_TOP),
		wave = tone.wave, amp = tone.amp, attack = 0.004, curve = 0.5, fm_ratio = 1, fm_index = tone.fm_index,
	}
end

-- What a word becomes, by its first letter: hard consonants beep (twice
-- for a long word), soft ones burble, m/n/l/r/w swoop, vowels whoop.
local function droid_kind(w: string, burble: boolean): string
	local c, two = string.sub(w, 1, 1), string.sub(w, 1, 2)
	if burble or two == "sh" or two == "ch" or two == "th" or string.find("sfzvhxj", c, 1, true) then
		return "burble"
	elseif string.find("ptkbdgcq", c, 1, true) then
		return if #w >= 6 then "double" else "beep"
	elseif string.find("mnlrw", c, 1, true) then
		return "swoop"
	end
	return "whoop"
end

-- A droid gesture's notes from time t around base pitch b; returns them and their end.
local function droid_motif(kind: string, t: number, b: number, tone: DroidTone): ({ synth.Note }, number)
	local sine: DroidTone = { wave = "sine", fm_index = 0, amp = 0.7, slide = 0, burble = false, pace = 1 }
	if kind == "whistle" then
		-- A wolf whistle: up, then down.
		local up = droid(sine, t, 0.14, b * 0.8, b * 2.2)
		up.curve = 0.4
		local down = droid(sine, t + 0.18, 0.26, b * 1.9, b * 0.9)
		down.bend = 2
		return { up, down }, t + 0.44
	elseif kind == "giggle" then
		local n = droid(tone, t, 0.28, b * 1.4, b * 1.6)
		n.steps, n.steps_hz = 7, 32
		return { n }, t + 0.28
	elseif kind == "hum" then
		local n = droid(tone, t, 0.36, b * 0.6, b * 0.65)
		n.wave, n.vib, n.vib_hz, n.attack = "tri", 1.2, 7, 0.03
		return { n }, t + 0.36
	elseif kind == "gasp" then
		local n = droid(sine, t, 0.09, b * 0.5, b * 2.4)
		n.curve = 0.4
		return { n }, t + 0.11
	elseif kind == "stutter" then
		local notes = {}
		for _, at in { 0, 0.06, 0.12 } do
			table.insert(notes, droid(tone, t + at, 0.035, b, b * 0.97))
		end
		return notes, t + 0.155
	elseif kind == "scream" then
		-- The long falling scream.
		local n = droid(tone, t, 0.6, b * 3, b * 0.45)
		n.wave, n.fm_index, n.vib, n.vib_hz, n.curve = "fm", 0.35, 1.5, 13, 0.4
		return { n }, t + 0.6
	end
	return {}, t
end

local function astromech(r: Reading, text: string): ({ synth.Note }, synth.Fx, number)
	local seed = hash(text .. r.mood .. r.voice .. "astromech")
	local rand = rng(seed)
	local report, question = M.parts(text)

	local E = r.energy
	local tone = DROID_TONE[r.voice] or DROID_TONE.chirp
	local base = 700 * 2 ^ (r.pitch * 14 / 12) -- ~700..1570 Hz
	local sd = lerp(0.09, 0.055, r.rate) * tone.pace
	local tension = (r.moods.worried or 0) + 0.6 * (r.moods.sheepish or 0)
	local wobble = 0.1 + math.clamp(1 - r.confidence, 0, 1) * 0.5 + tension * 0.4
	local range = (0.35 + 0.5 * E) * DROID_SPAN
	local gesture = M.gesture(r)

	local notes: { synth.Note } = {}
	local function hz(st: number): number
		return base * 2 ^ (st / 12)
	end

	-- Sings `list` from time t along `line`; the last word always swoops the
	-- way the phrase ends. Returns the end time and the accented note.
	local function sing(list: { string }, t: number, line: (number) -> number, glide: number, v: DroidTone): (number, synth.Note?)
		local accent = 1
		for i, w in list do
			if #w > #list[accent] then
				accent = i
			end
		end
		local stressed: synth.Note? = nil
		for i, w in list do
			local p = if #list == 1 then 0 else (i - 1) / (#list - 1)
			local final = i == #list
			local stress = if i == accent then 3 else 0
			local s = line(p) * DROID_SPAN + STEPS[hash(w) % #STEPS + 1] * range + stress
			local d = sd * (0.7 + 0.08 * math.min(#w, 8)) * (if i == accent then 1.2 else 1) * (if final then 1.5 else 1)
			local kind = if final then "final" else droid_kind(w, v.burble)
			local word: { synth.Note } = {}
			if kind == "beep" then
				table.insert(word, droid(v, t, d * 0.6, hz(s), hz(s + v.slide - 1)))
			elseif kind == "double" then
				local a = droid(v, t, d * 0.4, hz(s), hz(s - 1))
				local b = droid(v, t + d * 0.55, d * 0.45, hz(s + 4 + v.slide), hz(s + 3 + v.slide))
				table.insert(word, a)
				table.insert(word, b)
			elseif kind == "burble" then
				local n = droid(v, t, d * 1.2, hz(s), hz(s + glide * 0.5))
				n.steps, n.steps_hz = 4 + 4 * E, 22 + 14 * rand()
				table.insert(word, n)
			elseif kind == "swoop" then
				local n = droid(v, t, d * 1.2, hz(s - 4), hz(s + 3 + v.slide))
				n.bend = if hash(w) % 2 == 0 then 3 else -3
				table.insert(word, n)
			elseif kind == "whoop" then
				local n = droid(v, t, d * 1.1, hz(s), hz(s + v.slide))
				n.bend = if hash(w) % 2 == 0 then 5 else -4
				table.insert(word, n)
			else
				-- The last word lands the line, sliding the way the phrase ends.
				local land = line(1) * DROID_SPAN + stress
				table.insert(word, droid(v, t, d * 1.3, hz(land - glide * 0.6), hz(land + glide * 1.6)))
			end
			local finish = t
			for _, n in word do
				if kind ~= "burble" then
					-- Long words warble fast; the rest wobble with unease.
					n.vib = if #w >= 7 then 1.5 else wobble
					n.vib_hz = if #w >= 7 then 18 + 8 * rand() else 6 + 4 * E
				end
				table.insert(notes, n)
				finish = math.max(finish, n.t + n.d)
			end
			if i == accent then
				stressed = word[1]
			end
			t = finish + sd * math.max(0.1, 0.25 + SWING * (rand() - 0.5))
		end
		return t, stressed
	end

	local t = 0
	if LEADING[gesture] then
		local m, finish = droid_motif(gesture, t, base, tone)
		table.move(m, 1, #m, #notes + 1, notes)
		t = finish + 0.05
	end

	local top = CONTOUR[r.mood] or CONTOUR.calm
	local alt, altp = second(r.moods, r.mood)
	local blend = if alt and altp >= M.MIXED then altp / ((r.moods[r.mood] or 1) + altp) else 0
	local other = (alt and CONTOUR[alt]) or top
	local function report_line(p: number): number
		local w = blend * p
		return contour(top, p) * (1 - w) + contour(other, p) * w
	end
	local said = pick(report, M.REPORT_WORDS)
	if #said == 0 and r.request == "none" then
		said = { "ah" }
	end
	local stressed: synth.Note? = nil
	if #said > 0 then
		t, stressed = sing(said, t, report_line, lerp(top[4], other[4], blend) * DROID_SPAN, tone)
	end

	local joy = (r.moods.proud or 0) + (r.moods.excited or 0)
	if stressed and joy >= 0.3 then
		-- A happy pair of blips over the accented word.
		local f = stressed.f1
		table.insert(notes, droid(tone, stressed.t + 0.03, 0.05, f * 1.5, f * 1.6))
		table.insert(notes, droid(tone, stressed.t + 0.09, 0.06, f * 2, f * 2.1))
	end

	if gesture ~= "none" and not LEADING[gesture] then
		local m, finish = droid_motif(gesture, t + 0.02, base, tone)
		table.move(m, 1, #m, #notes + 1, notes)
		t = finish + 0.06
	end

	if r.request ~= "none" then
		local ask = ASK[r.request] or ASK.answer
		local asked = if #question > 0 then pick(question, 3) else ASK_WORDS[r.request] or ASK_WORDS.answer
		local valt, valtp = second(r.voices, r.voice)
		local v = if valt and valtp >= 0.2 then DROID_TONE[valt] or tone else tone
		if #said > 0 then
			t += sd * 0.8
		end
		sing(asked, t, function(p: number): number
			return contour(ask, p)
		end, ask[4] * DROID_SPAN, v)
	end

	return notes, { echo = lerp(0.2, 0.1, E), soften = DROID_SOFTEN_HZ }, seed
end

-- Babble mode -------------------------------------------------------------

local function babble(r: Reading, text: string): ({ synth.Note }, synth.Fx, number)
	local seed = hash(text .. r.mood .. r.voice)
	local rand = rng(seed)
	local report, question = M.parts(text)

	local E = r.energy
	local base = 230 * 2 ^ (r.pitch * 16 / 12) -- ~230..580 Hz
	local sd = lerp(0.11, 0.065, r.rate)
	local tension = (r.moods.worried or 0) + 0.6 * (r.moods.sheepish or 0)
	local vib = LILT + math.clamp(1 - r.confidence, 0, 1) * 0.4 + tension * 0.25
	local range = 0.35 + 0.5 * E
	local gesture = M.gesture(r)

	local notes: { synth.Note } = {}

	-- Sings `list` from time t along `line` (semitones over 0..1); returns the
	-- end time and the accented note.
	local function sing(list: { string }, t: number, line: (number) -> number, glide: number, voice: string): (number, synth.Note?)
		local accent = 1
		for i, w in list do
			if #w > #list[accent] then
				accent = i
			end
		end
		local consonants = CONSONANT[voice] or 0
		local stressed: synth.Note? = nil
		for i, w in list do
			local p = if #list == 1 then 0 else (i - 1) / (#list - 1)
			local final = i == #list
			local stress = if i == accent then 2.5 else 0
			local s0 = line(p) + STEPS[hash(w) % #STEPS + 1] * range + stress
			local s1 = s0 + glide * 0.6
			if #list == 1 then
				-- One word sings the whole line.
				s0, s1 = line(0) + stress, line(1) + glide + stress
			elseif final then
				-- The last word lands the line, gliding the way the phrase ends.
				s0, s1 = line(1) - glide * 0.3 + stress, line(1) + glide + stress
			end
			local d = sd * (0.65 + 0.06 * math.min(#w, 8)) * (if i == accent then 1.25 else 1) * (if final then 1.2 else 1)
			local v0 = VOWELS[string.match(w, "[aeiouy]") or "a"] or VOWELS.a
			local v1 = VOWELS[string.match(w, ".*([aeiouy])") or "a"] or v0

			-- The first consonant: a click, a hiss, or a scoop into the vowel.
			local c = string.sub(w, 1, 1)
			local two = string.sub(w, 1, 2)
			local start = t
			local scoop = 0
			if two == "sh" or two == "ch" or two == "th" or string.find("sfzvhxj", c, 1, true) then
				if consonants > 0 then
					local bright = if c == "s" or two == "sh" or c == "z" then 3800 else 2200
					table.insert(notes, {
						t = t, d = 0.04, f0 = bright, f1 = bright, wave = "noise" :: synth.Wave, amp = 0.3 * consonants,
						attack = 0.008, curve = 1.2,
					})
					start = t + 0.025
				end
			elseif string.find("ptkbdgcq", c, 1, true) then
				if consonants > 0 then
					table.insert(notes, {
						t = t, d = 0.014, f0 = 2800, f1 = 2800, wave = "noise" :: synth.Wave, amp = 0.35 * consonants,
						attack = 0.002, curve = 1.5,
					})
					start = t + 0.008
				end
			elseif string.find("mnlrw", c, 1, true) then
				scoop = -2
			end

			local note = syllable(voice, base * 2 ^ ((s0 + scoop) / 12), base * 2 ^ (s1 / 12), d, v0, v1, rand)
			note.t = start
			if scoop ~= 0 then
				note.attack = 0.02
			end
			note.vib = vib
			note.vib_hz = 5 + 4 * E
			table.insert(notes, note)
			if i == accent then
				stressed = note
			end
			t = start + note.d + sd * math.max(0.1, 0.3 + SWING * (rand() - 0.5))
		end
		return t, stressed
	end

	local t = 0
	if LEADING[gesture] then
		local m, finish = motif(gesture, t, base)
		table.move(m, 1, #m, #notes + 1, notes)
		t = finish + 0.05
	end

	-- The report, in the mood's intonation, bending toward a strong second mood.
	local top = CONTOUR[r.mood] or CONTOUR.calm
	local alt, altp = second(r.moods, r.mood)
	local blend = if alt and altp >= M.MIXED then altp / ((r.moods[r.mood] or 1) + altp) else 0
	local other = (alt and CONTOUR[alt]) or top
	local function report_line(p: number): number
		local w = blend * p
		return contour(top, p) * (1 - w) + contour(other, p) * w
	end
	local said = pick(report, M.REPORT_WORDS)
	if #said == 0 and r.request == "none" then
		-- Nothing to say in words: one syllable carries the mood.
		said = { "ah" }
	end
	local stressed: synth.Note? = nil
	if #said > 0 then
		t, stressed = sing(said, t, report_line, lerp(top[4], other[4], blend), r.voice)
	end

	local joy = (r.moods.proud or 0) + (r.moods.excited or 0)
	if stressed and joy >= 0.3 then
		-- A sparkle over the accented word when it went well.
		table.insert(notes, {
			t = stressed.t + 0.02, d = math.min(0.16, sd * 1.6), f0 = base * 3, f1 = base * 3.36,
			wave = "fm" :: synth.Wave,
			amp = 0.3, attack = 0.003, curve = 2.2, fm_ratio = 3.5, fm_index = 1.5,
		})
	end

	if gesture ~= "none" and not LEADING[gesture] then
		local m, finish = motif(gesture, t + 0.02, base)
		table.move(m, 1, #m, #notes + 1, notes)
		t = finish + 0.06
	end

	-- The request: the question's words, ending high, in the runner-up voice
	-- when Jev heard two.
	if r.request ~= "none" then
		local ask = ASK[r.request] or ASK.answer
		local asked = if #question > 0 then pick(question, 3) else ASK_WORDS[r.request] or ASK_WORDS.answer
		local valt, valtp = second(r.voices, r.voice)
		local v = if valt and valtp >= 0.2 then valt else r.voice
		if #said > 0 then
			t += sd * 0.8
		end
		sing(asked, t, function(p: number): number
			return contour(ask, p)
		end, ask[4], v)
	end

	return notes, { echo = lerp(0.3, 0.18, E) }, seed
end

-- Notes, effects and a seed for synth.render, in the given style
-- (astromech by default).
function M.compose(r: Reading, text: string, style: Style?): ({ synth.Note }, synth.Fx, number)
	if style == "babble" then
		return babble(r, text)
	end
	return astromech(r, text)
end

return M
