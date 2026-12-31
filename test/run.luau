--!strict
-- Checks for lib/. Run with `luau test/run.luau` from the plugin root.

local director = require("../lib/director")
local synth = require("../lib/synth")
local voice = require("../lib/voice")

local failures, passes = 0, 0

local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- A /v1/systemone answer in the real shape (2026-10-07), trimmed to our questions.
local function response(): any
	return {
		model = "jev-1.13.0",
		answers = {
			mood = {
				type = "choice", choice = "worried", confidence = 0.7,
				probabilities = { curious = 0.05, eager = 0.0, proud = 0.01, excited = 0, calm = 0.19, worried = 0.75, sheepish = 0 },
			},
			voice = {
				type = "choice", choice = "robot", confidence = 0.6,
				probabilities = { chirp = 0.1, blip = 0.25, bubble = 0, robot = 0.6, chatter = 0.05, whisper = 0 },
			},
			pitch = { type = "score", score = 1.93, probabilities = { ["0"] = 0.04, ["1"] = 0.06, ["2"] = 0.84, ["3"] = 0.05, ["4"] = 0.01 } },
			rate = { type = "score", probabilities = { ["0"] = 0, ["1"] = 0, ["2"] = 0, ["3"] = 0, ["4"] = 1 } },
			energy = { type = "score", score = 0, probabilities = { ["0"] = 1, ["1"] = 0, ["2"] = 0, ["3"] = 0, ["4"] = 0 } },
			request = {
				type = "choice", choice = "answer", confidence = 0.9,
				probabilities = { none = 0.05, answer = 0.85, approval = 0.08, help = 0.02 },
			},
			gesture = {
				type = "choice", choice = "gasp", confidence = 0.5,
				probabilities = { none = 0.3, whistle = 0, giggle = 0, hum = 0.15, gasp = 0.45, stutter = 0.1, scream = 0 },
			},
		},
	}
end

-- A local reading with one mood, voice, request and gesture.
local function reading(mood: string, v: string, request: string?, gesture: string?): voice.Reading
	local r = director.fallback({ event = "idle", text = "" })
	local function only(keys: { string }, pick: string): { [string]: number }
		local d = {}
		for _, k in keys do
			d[k] = if k == pick then 1 else 0
		end
		return d
	end
	r.mood, r.moods = mood, only(voice.MOODS, mood)
	r.voice, r.voices = v, only(voice.VOICES, v)
	r.request = request or "none"
	r.requests = only(voice.REQUESTS, r.request)
	r.asks = if r.request == "none" then 0 else 1
	r.gesture = gesture or "none"
	r.gestures = only(voice.GESTURES, r.gesture)
	return r
end

local function tonal(notes: { synth.Note }, wave: synth.Wave): { synth.Note }
	local out = {}
	for _, n in notes do
		if n.wave == wave then
			table.insert(out, n)
		end
	end
	return out
end

local function babble(r: voice.Reading, text: string): ({ synth.Note }, synth.Fx, number)
	return voice.compose(r, text, "babble")
end

local function peak_of(wav: string): number
	local peak = 0
	for i = 45, #wav - 1, 2 do
		local v = string.unpack("<i2", wav, i) :: number
		peak = math.max(peak, math.abs(v))
	end
	return peak
end

do
	local r = director.parse(response())
	check(r ~= nil, "parse accepts a full answer")
	if r then
		check(r.mood == "worried" and r.voice == "robot", "parse picks the top mood and voice")
		check(math.abs(r.pitch - 1.93 / 4) < 1e-9, "parse maps the expected score to 0..1")
		check(r.rate == 1, "parse computes the expectation when score is absent")
		check(r.energy == 0 and r.confidence == 0.7, "parse keeps energy and confidence")
		check(r.request == "answer" and math.abs(r.asks - 0.95) < 1e-9, "parse reads the request and how much it asks")
		check(r.gesture == "gasp" and r.gestures.gasp == 0.45, "parse reads the gesture")
		check(r.source == "jev" and r.model == "jev-1.13.0", "parse records the source and model")
	end

	local missing = response()
	missing.answers.gesture = nil
	check(director.parse(missing) == nil, "parse rejects a missing answer")
	local partial = response()
	partial.answers.request.probabilities.help = nil
	check(director.parse(partial) == nil, "parse rejects a distribution missing a key")
	check(director.parse("oops") == nil, "parse rejects a non-table")
end

do
	local req = director.request({ event = "idle", text = string.rep("é", 2000) .. "Ship it?" })
	check(req.model == "@judge", "request asks omp's judge role")
	local msg = req.state.message :: string
	check(utf8.len(msg) ~= nil, "excerpt cuts on character boundaries")
	check((utf8.len(msg) :: number) < 900, "excerpt is bounded")
	check(string.sub(msg, -8) == "Ship it?", "excerpt keeps the end, where questions sit")
	local q = req.questions
	check(q.pitch.type == "score" and #q.pitch.criteria == 5, "score questions have five levels")
	for _, k in voice.REQUESTS do
		check(type(q.request.criteria[k]) == "string", "the request question offers " .. k)
	end
	for _, k in voice.GESTURES do
		check(type(q.gesture.criteria[k]) == "string", "the gesture question offers " .. k)
	end
	local bad = director.request({ event = "idle", text = "ok \255\254 done" })
	check(utf8.len(bad.state.message) ~= nil, "excerpt drops invalid UTF-8")
end

do
	local report, question = voice.parts("Built it. Tests pass (12/12). Should I push to `main` now? Thanks.")
	check(table.concat(report, " ") == "built it", "the report is the first statement")
	check(table.concat(question, " ") == "should i push to now", "the request is the last question, code removed")
	local plain, none = voice.parts("Deployed the preview. Everything is green.")
	check(table.concat(plain, " ") == "deployed the preview" and #none == 0, "a plain report has no question")
	local bare, merge = voice.parts("Merge it?")
	check(#bare == 0 and table.concat(merge, " ") == "merge it", "a bare question has no report")
	local empty = voice.parts("")
	check(#empty == 0, "empty text has no words")
end

do
	local asks = director.fallback({ event = "idle", text = "Want me to merge?  \n" })
	check(asks.mood == "curious" and asks.request == "answer" and asks.source == "local", "fallback hears a trailing question")
	local done = director.fallback({ event = "idle", text = "Done." })
	check(done.mood == "calm" and done.request == "none" and done.gesture == "none", "fallback is calm for a plain finish")
	local blocked = director.fallback({ event = "waiting_input", text = "" })
	check(blocked.asks == 1, "fallback treats waiting_input as a question")
end

do
	local r = director.parse(response()) :: voice.Reading
	local text = "Two redirects still 404. Push the fix to main, or open a PR first?"
	local a, fxa, seeda = babble(r, text)
	local b, _, seedb = babble(r, text)
	local same = seeda == seedb and #a == #b
	for i = 1, math.min(#a, #b) do
		if a[i].f0 ~= b[i].f0 or a[i].t ~= b[i].t or a[i].wave ~= b[i].wave then
			same = false
		end
	end
	check(same, "the same message composes identical notes")

	-- Same mood, different words: a different tune.
	local calm = reading("calm", "blip")
	local function tune(t: string): string
		local notes = babble(calm, t)
		local parts = {}
		for _, n in tonal(notes, "square") do
			table.insert(parts, string.format("%.0f/%.3f", n.f0, n.d))
		end
		return table.concat(parts, " ")
	end
	check(tune("Updated the README with the new commands.") ~= tune("Bumped the lockfile and cleaned the cache."), "different messages in one mood sound different")

	-- The report follows the mood: worry droops, excitement climbs.
	local worried = tonal(babble(reading("worried", "robot"), "The deploy failed while uploading every asset."), "saw")
	check(#worried >= 3 and worried[#worried].f1 < worried[1].f0, "a worried report droops")
	local excited = tonal(babble(reading("excited", "robot"), "The launch is live and every check passes."), "saw")
	check(excited[#excited].f1 > excited[1].f0, "an excited report climbs")

	-- A worried question: the report droops, then the request ends high.
	local q = tonal(babble(reading("worried", "robot", "answer"), text), "saw")
	local last = q[#q]
	check(last.f1 > last.f0 and last.f1 > q[1].f0, "a request ends rising, above where it started")
	local blank = tonal(babble(reading("curious", "robot", "help"), ""), "saw")
	check(#blank == 2, "a request without a question in the text still babbles")

	local long = "I migrated every route handler to the new router and rewrote the tests around it."
	check(#tonal(babble(reading("proud", "robot"), long), "saw") == voice.REPORT_WORDS, "a long report is cut to a few words")

	-- Gestures: Jev's pick when likely enough; a gasp opens, a whistle follows.
	local unsure = reading("proud", "robot", nil, "giggle")
	unsure.gestures.giggle, unsure.gestures.none = 0.2, 0.8
	check(voice.gesture(unsure) == "none", "an unlikely gesture is skipped")
	local gasp = babble(reading("worried", "robot", nil, "gasp"), "The deploy failed.")
	check(gasp[1].wave == "noise" and gasp[1].t == 0 and gasp[1].d >= 0.1, "a gasp opens the phrase")
	local whistle = babble(reading("excited", "robot", nil, "whistle"), "Shipped it.")
	local lastsine = 0
	for _, n in whistle do
		if n.wave == "sine" then
			lastsine = math.max(lastsine, n.t)
		end
	end
	local spoken = tonal(whistle, "saw")
	check(lastsine > spoken[#spoken].t, "a whistle comes after the report")

	local wav, secs = synth.render(a, fxa, seeda)
	check(string.sub(wav, 1, 4) == "RIFF" and string.sub(wav, 9, 12) == "WAVE", "render writes a WAV header")
	check(#wav == 44 + math.floor(secs * synth.RATE + 0.5) * 2, "WAV length matches the rendered seconds")
	check(secs < 2.0, "a report and a question end within two seconds")
	local target = synth.PEAK * 32767
	check(peak_of(wav) > target * 0.95 and peak_of(wav) < target * 1.01, "render peaks at the soft level, never full scale")
	local slow = reading("sheepish", "whisper", "help", "scream")
	slow.rate = 0
	local _, longest = synth.render(babble(slow, long .. " Can you check the staging credentials for me?"))
	check(longest < 2.5, "even the slowest, wordiest turn ends within two and a half seconds")
end

-- astromech mode: the same reading and words, sung as a droid.
do
	local text = "Two redirects still 404. Push the fix to main, or open a PR first?"
	local function mean_f0(notes: { synth.Note }): number
		local sum = 0
		for _, n in notes do
			sum += n.f0
		end
		return sum / #notes
	end
	local robot = reading("worried", "robot", "answer")
	-- No style: astromech is the default.
	local droid = voice.compose(robot, text)
	local pure = true
	for _, n in droid do
		if n.formant or n.wave == "noise" or n.wave == "saw" or n.wave == "square" then
			pure = false
		end
	end
	check(pure, "Astromech mode sings pure tones, without vowels or noise")
	check(mean_f0(droid) > 2 * mean_f0(tonal(babble(robot, text), "saw")), "Astromech mode sings well above the babble")

	local last = droid[#droid]
	check(last.f1 > last.f0, "an astromech request ends rising")
	local report = voice.compose(reading("worried", "robot"), "The deploy failed while uploading every asset.", "astromech")
	check(report[#report].f1 < report[1].f0, "a worried astromech report droops")

	local chatter = voice.compose(reading("calm", "chatter"), "Shipped the fix to staging.", "astromech")
	check((chatter[1].steps or 0) > 0, "chatter burbles in astromech mode")

	local loud = reading("excited", "chirp", "approval", "scream")
	loud.pitch, loud.energy = 1, 1
	local top = 0
	for _, n in voice.compose(loud, "Everything launched, every check passes, all live. Ship it?", "astromech") do
		top = math.max(top, n.f0, n.f1)
	end
	check(top <= voice.DROID_TOP, "Astromech mode never sings above its top note")

	local a = synth.render(voice.compose(robot, text, "astromech"))
	local b = synth.render(voice.compose(robot, text, "astromech"))
	check(a == b, "the same message sounds the same in astromech mode, burbles included")

	local slow = reading("sheepish", "whisper", "help", "scream")
	slow.rate = 0
	local long = "I migrated every route handler to the new router and rewrote the tests around it."
	local _, secs = synth.render(voice.compose(slow, long .. " Can you check the staging credentials for me?", "astromech"))
	check(secs < 2.5, "even the slowest, wordiest astromech turn ends within two and a half seconds")
end

print(string.format("%d passed, %d failed", passes, failures))
if failures > 0 then
	error("test failures")
end
