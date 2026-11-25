-- Provider kinds turn a completion request into an HTTP call and read the reply.
-- A provider entry is { kind, url, key_env, model }; add your own in setup().
--   fim    OpenAI-style /completions with prompt+suffix (DeepSeek, Codestral, Ollama, llama.cpp)
--   chat   OpenAI-style /chat/completions (OpenAI, OpenRouter, Groq, Ollama, ...)
--   gemini Google generateContent
--
-- req = { prefix, suffix, files = {{name, text}}, commentstring, max_tokens }
local M = {}

local SYSTEM = "You are a code completion engine. Complete the code at <CURSOR> so it fits the text "
	.. "before and after it. Use the reference files only as context; if one is a mentor chat, follow "
	.. "its advice and API names over your own habits. Output only the text to insert: "
	.. "no explanation, no markdown fences, do not repeat existing code."

local function chat_prompt(req)
	local parts = {}
	for _, f in ipairs(req.files) do
		parts[#parts + 1] = ("<reference file=%q>\n%s\n</reference>"):format(f.name, f.text)
	end
	parts[#parts + 1] = "<code>\n" .. req.prefix .. "<CURSOR>" .. req.suffix .. "\n</code>"
	return table.concat(parts, "\n\n")
end

-- FIM has no room for instructions, so reference files go in as comments.
local function fim_prompt(req)
	local cs = req.commentstring:find("%%s") and req.commentstring or "# %s"
	local parts = {}
	for _, f in ipairs(req.files) do
		parts[#parts + 1] = cs:format("reference: " .. f.name)
		for line in (f.text .. "\n"):gmatch("(.-)\n") do
			parts[#parts + 1] = cs:format(line)
		end
	end
	parts[#parts + 1] = req.prefix
	return table.concat(parts, "\n")
end

M.kinds = {
	fim = {
		build = function(p, key, req)
			return p.url,
				{ Authorization = "Bearer " .. key },
				{ model = p.model, prompt = fim_prompt(req), suffix = req.suffix, max_tokens = req.max_tokens, temperature = 0 }
		end,
		parse = function(r)
			return r.choices[1].text
		end,
	},
	chat = {
		build = function(p, key, req)
			return p.url,
				{ Authorization = "Bearer " .. key },
				{
					model = p.model,
					max_tokens = req.max_tokens,
					temperature = 0,
					messages = {
						{ role = "system", content = SYSTEM },
						{ role = "user", content = chat_prompt(req) },
					},
				}
		end,
		parse = function(r)
			return r.choices[1].message.content
		end,
	},
	gemini = {
		build = function(p, key, req)
			return p.url:format(p.model),
				{ ["x-goog-api-key"] = key },
				{
					systemInstruction = { parts = { { text = SYSTEM } } },
					contents = { { role = "user", parts = { { text = chat_prompt(req) } } } },
					generationConfig = { maxOutputTokens = req.max_tokens, temperature = 0 },
				}
		end,
		parse = function(r)
			return r.candidates[1].content.parts[1].text
		end,
	},
}

-- Runs the local novacode CLI, so any model from your subscriptions works with no API key.
-- `novacode --bare` is one model call: no tools, system prompt, session, hooks or reminders.
-- shortcut: still a process start per call; move to a persistent `novacode --rpc` if too slow.
M.kinds.novacode = {
	exec = function(p, req)
		local prompt = SYSTEM
			.. " Your whole reply must start with <completion> followed by the text to insert. "
			.. "Never explain, never ask questions, never admit uncertainty: guess the most likely text.\n\n"
			.. chat_prompt(req)
		return {
			"novacode", "--bare", "-p", prompt,
			"-m", p.model .. ":" .. (p.thinking or "off"),
			"--stop", "</completion>", "--max-tokens", tostring(req.max_tokens),
		}
	end,
	parse = function(text)
		-- --stop cuts the reply at the closing tag. Keep what follows the last opening tag;
		-- show nothing when the tag is missing.
		local after = text:match(".*<completion>(.*)$")
		return after and (after:gsub("</completion>.*$", "")) or ""
	end,
}

M.defaults = {
	novacode = { kind = "novacode", model = "claude/claude-haiku-5-5" },
	deepseek = {
		kind = "fim",
		url = "https://api.deepseek.com/beta/completions",
		key_env = "DEEPSEEK_API",
		model = "deepseek-flash",
	},
	openai = {
		kind = "chat",
		url = "https://api.openai.com/v1/chat/completions",
		key_env = "OPENAI_API_KEY",
		model = "gpt-4.1-mini",
	},
	gemini = {
		kind = "gemini",
		url = "https://generativelanguage.googleapis.com/v1beta/models/%s:generateContent",
		key_env = "GEMINI_API_KEY",
		model = "gemini-2.0-flash",
	},
}

return M
