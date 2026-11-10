--!strict
-- Number and time formatting for UI text.

local SUFFIXES: { { value: number, suffix: string } } = {
	{ value = 1e9, suffix = "B" },
	{ value = 1e6, suffix = "M" },
	{ value = 1e3, suffix = "K" },
}

local Format = {}

local function oneDecimal(x: number): string
	local text = string.format("%.1f", math.floor(x * 10 + 0.5) / 10)
	return (string.gsub(text, "%.0$", ""))
end

-- Below 1000: rounded integer. From 1000: one decimal with K/M/B, trailing ".0" dropped.
function Format.number(n: number): string
	if n ~= n then
		return "0"
	end
	local sign = if n < 0 then "-" else ""
	local abs = math.abs(n)
	local rounded = math.floor(abs + 0.5)
	if rounded < 1000 then
		return sign .. tostring(rounded)
	end
	-- Pick the largest suffix; promote when rounding reaches 1000 of the current unit (999.95K -> 1M).
	for i, entry in SUFFIXES do
		if abs >= entry.value then
			local scaled = math.floor(abs / entry.value * 10 + 0.5) / 10
			if scaled >= 1000 and i > 1 then
				local bigger = SUFFIXES[i - 1]
				return sign .. oneDecimal(abs / bigger.value) .. bigger.suffix
			end
			return sign .. oneDecimal(abs / entry.value) .. entry.suffix
		end
	end
	-- 999.5..999.99 rounds to 1000 but is below the K threshold.
	return sign .. "1K"
end

-- "m:ss" below one hour, "h:mm:ss" otherwise. Never negative.
function Format.time(seconds: number): string
	if seconds ~= seconds then
		seconds = 0
	end
	local total = math.max(0, math.floor(seconds))
	local h = total // 3600
	local m = (total % 3600) // 60
	local s = total % 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s)
	end
	return string.format("%d:%02d", m, s)
end

return Format
