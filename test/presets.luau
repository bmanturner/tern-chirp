--!strict
-- Renders one WAV per preset and style for listening; prints
-- `name<TAB>seconds<TAB>ms<TAB>hex` lines that bin/audition.mjs writes to
-- files, babble mode under `babble/`. Luau's CLI has no file I/O.

local synth = require("../lib/synth")
local voice = require("../lib/voice")

type Preset = {
	name: string, mood: string, also: string?, voice: string, alt: string?,
	pitch: number, rate: number, energy: number, request: string?, gesture: string?, confidence: number, text: string,
}

local PRESETS: { Preset } = {
	-- One mood each: the words make the tune, the mood its shape.
	{ name = "1-curious", mood = "curious", voice = "chirp", pitch = 0.6, rate = 0.55, energy = 0.5, request = "answer", confidence = 0.85,
		text = "Should I push the redirect fix to main, or open a PR first?" },
	{ name = "1-eager", mood = "eager", voice = "blip", pitch = 0.55, rate = 0.75, energy = 0.7, request = "approval", confidence = 0.8,
		text = "The migration is ready. Want me to run it on staging?" },
	{ name = "1-proud", mood = "proud", voice = "bubble", pitch = 0.6, rate = 0.5, energy = 0.55, confidence = 0.85,
		text = "Built the city pages and all 28 checks pass." },
	{ name = "1-excited-whistle", mood = "excited", voice = "chirp", pitch = 0.8, rate = 0.85, energy = 0.95, gesture = "whistle", confidence = 0.9,
		text = "Launch is live, every redirect returns 301 and the forms deliver." },
	{ name = "1-calm", mood = "calm", voice = "blip", pitch = 0.45, rate = 0.45, energy = 0.3, confidence = 0.9,
		text = "Updated the README with the new commands." },
	{ name = "1-worried", mood = "worried", voice = "robot", pitch = 0.3, rate = 0.45, energy = 0.5, confidence = 0.8,
		text = "The deploy failed: Wrangler returned 403 on the asset upload." },
	{ name = "1-sheepish", mood = "sheepish", voice = "whisper", pitch = 0.35, rate = 0.3, energy = 0.25, confidence = 0.8,
		text = "Sorry, I could not reproduce the bug and reverted my change." },
	-- Two parts: what happened, then what the agent wants.
	{ name = "2-worried-help", mood = "worried", voice = "robot", alt = "chirp", pitch = 0.35, rate = 0.5, energy = 0.6, request = "help", gesture = "gasp", confidence = 0.6,
		text = "Two redirects still 404. Can you check the Cloudflare token?" },
	{ name = "2-proud-sheepish", mood = "proud", also = "sheepish", voice = "bubble", alt = "whisper", pitch = 0.55, rate = 0.5, energy = 0.5, confidence = 0.55,
		text = "Most pages shipped, but I skipped the two I could not verify." },
	{ name = "2-calm-chatter-answer", mood = "calm", voice = "chatter", pitch = 0.5, rate = 0.8, energy = 0.6, request = "answer", gesture = "hum", confidence = 0.6,
		text = "Here is the audit: twelve thin pages and four broken links. Want the fix list?" },
}

local function spread(keys: { string }, top: string, also: string?, p: number): { [string]: number }
	local d = {}
	for _, k in keys do
		d[k] = if k == top then p elseif k == also then 1 - p elseif also then 0 else (1 - p) / (#keys - 1)
	end
	return d
end

for _, pr in PRESETS do
	local voices = {}
	for _, v in voice.VOICES do
		voices[v] = if v == pr.voice then 0.6 elseif v == pr.alt then 0.3 else 0.02
	end
	local request = pr.request or "none"
	local gesture = pr.gesture or "none"
	local r: voice.Reading = {
		mood = pr.mood, moods = spread(voice.MOODS, pr.mood, pr.also, pr.confidence),
		voice = pr.voice, voices = voices,
		pitch = pr.pitch, rate = pr.rate, energy = pr.energy,
		request = request, requests = spread(voice.REQUESTS, request, nil, 0.9),
		asks = if request == "none" then 0.1 else 0.9,
		gesture = gesture, gestures = spread(voice.GESTURES, gesture, nil, 0.7),
		confidence = pr.confidence, source = "local", model = nil,
	}
	for _, style: voice.Style in { "astromech", "babble" } do
		local started = os.clock()
		local notes, fx, seed = voice.compose(r, pr.text, style)
		local wav, secs = synth.render(notes, fx, seed)
		local ms = (os.clock() - started) * 1000
		local hex = string.gsub(wav, ".", function(c: string): string
			return string.format("%02x", string.byte(c))
		end)
		local name = if style == "babble" then "babble/" .. pr.name else pr.name
		print(string.format("%s\t%.2f\t%.1f\t%s", name, secs, ms, hex))
	end
end
