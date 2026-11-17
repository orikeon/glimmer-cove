--!strict
-- Tiny readers for replicated State values (and any untrusted `any`): each returns the value when it has the
-- expected type, otherwise the default. Same semantics as the local copies in the panels:
--   num(v, default?)  number and not NaN, else default (0). +-inf passes, like the panel copies.
--   tbl(v)            table, else a new empty table.
--   str(v, default?)  string, else default ("").
--   positiveInt(v)    true for a whole number > 0 (NaN / +-inf rejected); a marketplace id, Id 0 = disabled.
-- Differing copy (keep it local when that panel switches over): CatchFx.num also rejects +-inf.
local Read = {}

function Read.num(v: any, default: number?): number
	return if type(v) == "number" and v == v then v else (default or 0)
end

function Read.tbl(v: any): { [any]: any }
	return if type(v) == "table" then v else {}
end

function Read.str(v: any, default: string?): string
	return if type(v) == "string" then v else (default or "")
end

function Read.positiveInt(v: any): boolean
	return type(v) == "number" and v == v and v > 0 and v % 1 == 0
end

return Read
