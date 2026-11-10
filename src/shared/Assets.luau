--!strict
local IDS: {[string]: string} = {
	-- IDS-BEGIN
	-- IDS-END
}

local Assets = {}

function Assets.get(name: string): string?
	return IDS[name]
end

return Assets
