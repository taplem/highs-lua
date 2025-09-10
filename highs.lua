local ffi = require "ffi"
local getmetatable, type = getmetatable, type
require "table.clear"

-- TODO: detect
ffi.cdef "typedef int HighsInt";

ffi.cdef [[
typedef struct Highs Highs;
Highs *Highs_create(void);
void Highs_destroy(Highs *);
const char *Highs_version(void);
HighsInt Highs_presolve(Highs *);
HighsInt Highs_run(Highs *);
HighsInt Highs_getIntInfoValue(Highs *, const char *, HighsInt *);
HighsInt Highs_getDoubleInfoValue(Highs *, const char *, double *);
HighsInt Highs_getInt64InfoValue(Highs *, const char *, int64_t *);
HighsInt Highs_getInfoType(Highs *, const char *, HighsInt *);
HighsInt Highs_getSolution(Highs *, double *, double *, double *, double *);
HighsInt Highs_getModelStatus(Highs *);
HighsInt Highs_getDualRay(Highs *, HighsInt *, double *);
HighsInt Highs_addCols(Highs *, HighsInt, double *, double *, double *, HighsInt, HighsInt *, HighsInt *, double *);
HighsInt Highs_addRows(Highs *, HighsInt, double *, double *, HighsInt, HighsInt *, HighsInt *, double *);
HighsInt Highs_changeObjectiveSense(Highs *, HighsInt);
HighsInt Highs_changeColsCostBySet(Highs *, HighsInt, HighsInt *, double *);
HighsInt Highs_deleteColsBySet(Highs *, HighsInt, HighsInt *);
HighsInt Highs_deleteRowsBySet(Highs *, HighsInt, HighsInt *);
HighsInt Highs_setHighsOptionValue(Highs *, const char *, const char *);
HighsInt Highs_getNumCol(Highs *);
HighsInt Highs_getNumRow(Highs *);
HighsInt Highs_getNumNz(Highs *);
]]

local C = pcall(function() return ffi.C.Highs_version end) and ffi.C
	or ffi.load(os.getenv("LIBHIGHS") or "highs")

local tmp_value = ffi.new [[ union {
	HighsInt int_[1];
	int64_t i64[1];
	double f64[1];
} ]]

local kHighsInfoTypeInt64 = -1
local kHighsInfoTypeInt = 1
local kHighsInfoTypeDouble = 2

local kHighsModelStatusNotset = 0
local kHighsModelStatusLoadError = 1
local kHighsModelStatusModelError = 2
local kHighsModelStatusPresolveError = 3
local kHighsModelStatusSolveError = 4
local kHighsModelStatusPostsolveError = 5
local kHighsModelStatusModelEmpty = 6
local kHighsModelStatusOptimal = 7
local kHighsModelStatusInfeasible = 8
local kHighsModelStatusUnboundedOrInfeasible = 9
local kHighsModelStatusUnbounded = 10
local kHighsModelStatusObjectiveBound = 11
local kHighsModelStatusObjectiveTarget = 12
local kHighsModelStatusTimeLimit = 13
local kHighsModelStatusIterationLimit = 14
local kHighsModelStatusUnknown = 15
local kHighsModelStatusSolutionLimit = 16
local kHighsModelStatusInterrupt = 17

local MODEL_STATUS = {
	[kHighsModelStatusNotset]                = "not_set",
	[kHighsModelStatusLoadError]             = "load_error",
	[kHighsModelStatusModelError]            = "model_error",
	[kHighsModelStatusPresolveError]         = "presolve_error",
	[kHighsModelStatusSolveError]            = "solve_error",
	[kHighsModelStatusPostsolveError]        = "postsolve_error",
	[kHighsModelStatusModelEmpty]            = "model_empty",
	[kHighsModelStatusOptimal]               = "optimal",
	[kHighsModelStatusInfeasible]            = "infeasible",
	[kHighsModelStatusUnboundedOrInfeasible] = "unbounded_or_infeasible",
	[kHighsModelStatusUnbounded]             = "unbounded",
	[kHighsModelStatusObjectiveBound]        = "objective_bound",
	[kHighsModelStatusObjectiveTarget]       = "objective_target",
	[kHighsModelStatusTimeLimit]             = "time_limit",
	[kHighsModelStatusIterationLimit]        = "iteration_limit",
	[kHighsModelStatusUnknown]               = "unknown",
	[kHighsModelStatusSolutionLimit]         = "solution_limit",
	[kHighsModelStatusInterrupt]             = "interrupt"
}

---- Auxiliary -----------------------------------------------------------------

local function vec_reset(vec)
	vec.n = 0
	return vec
end

local function vec_realloc(vec, newcap)
	local newi = ffi.new("int[?]", newcap)
	local newv = ffi.new(vec.t, newcap)
	if vec.n > 0 then
		ffi.copy(newi, vec.i, vec.n*ffi.sizeof("int"))
		ffi.copy(newv, vec.v, ffi.sizeof(vec.t, vec.n))
	end
	vec.i = newi
	vec.v = newv
	vec.cap = newcap
end

local function vec_set(vec, i, v)
	if v == 0 then return vec end
	local idx = vec.n
	if idx >= vec.cap then
		vec_realloc(vec, vec.cap == 0 and 8 or vec.cap*2)
	end
	if type(i) == "table" then
		i = assert(i.index, "index must be a row or column")
	end
	vec.n = idx+1
	vec.i[idx] = i
	vec.v[idx] = v
	return vec
end

local function vec_settab(vec, tab)
	for k,v in pairs(tab) do
		vec_set(vec, k, v)
	end
	return vec
end

local function vec_setvec(vec, other)
	if vec.n+other.n > vec.cap then
		vec_realloc(vec, math.max(vec.n+other.n, vec.cap*2))
	end
	ffi.copy(vec.i+vec.n, other.i, other.n*ffi.sizeof("int"))
	ffi.copy(vec.v+vec.n, other.v, ffi.sizeof(other.t, other.n))
	vec.n = vec.n + other.n
end

local function vec__tostring(vec)
	local buf = buffer.new()
	buf:put("[")
	for i=0, vec.n-1 do
		buf:putf(" %d:%g", vec.i[i], vec.v[i])
	end
	buf:put(" ]")
	return tostring(buf)
end

local vec_mt = {
	reset      = vec_reset,
	set        = vec_set,
	settab     = vec_settab,
	setvec     = vec_setvec,
	__tostring = vec__tostring
}
vec_mt.__index = vec_mt

local function isvec(x)
	return getmetatable(x) == vec_mt
end

local function vec_setx(vec, x)
	if isvec(x) then
		vec_setvec(vec, x)
	elseif x then
		vec_settab(vec, x)
	end
end
vec_mt.setx = vec_setx

local doublearray_ct = ffi.typeof("double[?]")
local function vec(t)
	return setmetatable({
		i   = nil,
		v   = nil,
		n   = 0,
		cap = 0,
		t   = t and ffi.typeof("$[?]", ffi.typeof(t)) or doublearray_ct
	}, vec_mt)
end

---- Error handling ------------------------------------------------------------

-- i don't think highs provides any error messages in the API, unfortunately.
local function check(x)
	if x < 0 then
		error("HiGHS API call failed", 2)
	end
end

---- Variables and constraints -------------------------------------------------

local function notinmodel()
	error("object is not in model")
end

local removed_mt = {
	remove = notinmodel
}
removed_mt.__index = removed_mt

local function isremoved(x)
	return getmetatable(x) == removed_mt
end

local function obj_remove(obj)
	setmetatable(obj, removed_mt)
end

local obj_mt = {
	remove = obj_remove
}
obj_mt.__index = obj_mt

---- HiGHS ---------------------------------------------------------------------

local function tovec(model, x)
	if not isvec(x) then
		local v = model.tmp_vec:reset()
		if x then
			v:settab(x)
		end
		return v
	else
		return x
	end
end

local function syncobjs(objs, num)
	local index = 0
	local delidx
	local delidxn = 0
	for i=0, num-1 do
		if isremoved(objs[i]) then
			if not delidx then delidx = {} end
			if objs[i].index then
				delidx[delidxn] = objs[i].index
				delidxn = delidxn+1
			end
		else
			objs[i].index = index
			index = index+1
		end
	end
	if delidx then
		index = 0
		for i=0, num-1 do
			if not isremoved(objs[i]) then
				objs[index] = objs[i]
				index = index+1
			end
		end
		while index<num do
			objs[index] = nil
			index = index+1
		end
		return delidxn, ffi.new("HighsInt[?]", delidxn, delidx)
	end
end

local function sync(model)
	if model.pending_col_n > 0 then
		check(C.Highs_addCols(model.raw, model.pending_col_n, model.pending_col_obj,
			model.pending_col_lb, model.pending_col_ub, model.pending_cols.n,
			model.pending_col_starts, model.pending_cols.i, model.pending_cols.v))
		model.pending_col_n = 0
		model.pending_cols:reset()
	end
	if model.pending_row_n > 0 then
		check(C.Highs_addRows(model.raw, model.pending_row_n, model.pending_row_lb,
			model.pending_row_ub, model.pending_rows.n, model.pending_row_starts,
			model.pending_rows.i, model.pending_rows.v))
		model.pending_row_n = 0
		model.pending_rows:reset()
	end
	local ndelvars, delvars = syncobjs(model.vars, model.nvar)
	if ndelvars then
		model.nvar = model.nvar - ndelvars
		check(C.Highs_deleteColsBySet(model.raw, ndelvars, delvars))
	end
	local ndelconstr, delconstr = syncobjs(model.constrs, model.nconstr)
	if ndelconstr then
		model.nconstr = model.nconstr - ndelconstr
		check(C.Highs_deleteRowsBySet(model.raw, ndelconstr, delconstr))
	end
end

local function model_addvar(model, col, obj, lb, ub)
	if model.pending_row_n > 0 then
		sync(model)
	end
	if model.pending_col_n >= model.pending_col_cap then
		model.pending_col_cap    = math.max(model.pending_col_cap, 8)*2
		local pending_col_obj    = ffi.new("double[?]", model.pending_col_cap)
		local pending_col_lb     = ffi.new("double[?]", model.pending_col_cap)
		local pending_col_ub     = ffi.new("double[?]", model.pending_col_cap)
		local pending_col_starts = ffi.new("HighsInt[?]", model.pending_col_cap)
		if model.pending_col_n > 0 then
			ffi.copy(pending_col_obj, model.pending_col_obj, model.pending_col_n*ffi.sizeof("double"))
			ffi.copy(pending_col_lb, model.pending_col_lb, model.pending_col_n*ffi.sizeof("double"))
			ffi.copy(pending_col_ub, model.pending_col_ub, model.pending_col_n*ffi.sizeof("double"))
			ffi.copy(pending_col_starts, model.pending_col_starts, model.pending_col_n*ffi.sizeof("HighsInt"))
		end
		model.pending_col_obj = pending_col_obj
		model.pending_col_lb = pending_col_lb
		model.pending_col_ub = pending_col_ub
		model.pending_col_starts = pending_col_starts
	end
	model.pending_col_obj[model.pending_col_n] = obj or 0
	model.pending_col_lb[model.pending_col_n] = lb or 0
	model.pending_col_ub[model.pending_col_n] = ub or math.huge
	model.pending_col_starts[model.pending_col_n] = model.pending_cols.n
	model.pending_col_n = model.pending_col_n + 1
	model.pending_cols:setx(col)
	local v = setmetatable({index=model.nvar}, obj_mt)
	model.vars[model.nvar] = v
	model.nvar = model.nvar+1
	return v
end

local function model_newvar(model, info)
	return model_addvar(model, info.col, info.obj, info.lb, info.ub)
end

local function model_addconstr(model, row, lb, ub)
	if model.pending_col_n > 0 then
		sync(model)
	end
	if model.pending_row_n >= model.pending_row_cap then
		model.pending_row_cap    = math.max(model.pending_row_cap, 8)*2
		local pending_row_lb     = ffi.new("double[?]", model.pending_row_cap)
		local pending_row_ub     = ffi.new("double[?]", model.pending_row_cap)
		local pending_row_starts = ffi.new("HighsInt[?]", model.pending_row_cap)
		if model.pending_row_n > 0 then
			ffi.copy(pending_row_lb, model.pending_row_lb, model.pending_row_n*ffi.sizeof("double"))
			ffi.copy(pending_row_ub, model.pending_row_ub, model.pending_row_n*ffi.sizeof("double"))
			ffi.copy(pending_row_starts, model.pending_row_starts, model.pending_row_n*ffi.sizeof("HighsInt"))
		end
		model.pending_row_lb = pending_row_lb
		model.pending_row_ub = pending_row_ub
		model.pending_row_starts = pending_row_starts
	end
	model.pending_row_lb[model.pending_row_n] = lb or -math.huge
	model.pending_row_ub[model.pending_row_n] = ub or math.huge
	model.pending_row_starts[model.pending_row_n] = model.pending_rows.n
	model.pending_row_n = model.pending_row_n + 1
	model.pending_rows:setx(row)
	local c = setmetatable({index=model.nconstr}, obj_mt)
	model.constrs[model.nconstr] = c
	model.nconstr = model.nconstr+1
	return c
end

local function model_newconstr(model, info)
	return model_addconstr(model, info.row, info.lb, info.ub)
end

local function model_presolve(model)
	sync(model)
	check(C.Highs_presolve(model.raw))
end

local function model_optimize(model)
	sync(model)
	check(C.Highs_run(model.raw))
end

-- unfortunately the api doesn't let you get only the indices you want.
local function model_getsolution(model, col_primal, col_dual, row_primal, row_dual)
	if col_primal == true then col_primal = ffi.new(doublearray_ct, model.nvar) end
	if col_dual == true then col_dual = ffi.new(doublearray_ct, model.nvar) end
	if row_primal == true then row_primal = ffi.new(doublearray_ct, model.nconstr) end
	if row_dual == true then row_dual = ffi.new(doublearray_ct, model.nconstr) end
	check(C.Highs_getSolution(model.raw, col_primal, col_dual, row_primal, row_dual))
	return col_primal, col_dual, row_primal, row_dual
end

local function model_setobjective(model, obj, sense)
	sync(model)
	if obj then
		obj = tovec(model, obj)
		check(C.Highs_changeColsCostBySet(model.raw, obj.n, obj.i, obj.v))
	end
	if sense then
		if sense == "max" then sense = -1 end
		if sense == "min" then sense = 1 end
		check(C.Highs_changeObjectiveSense(model.raw, sense))
	end
end

local function model_status(model)
	return MODEL_STATUS[C.Highs_getModelStatus(model.raw)]
end

local function model_set(model, option, value)
	check(C.Highs_setHighsOptionValue(model.raw, option, tostring(value)))
end

local function model_getdualray(model, dst)
	if not dst then dst = ffi.new(doublearray_ct, model.nconstr) end
	check(C.Highs_getDualRay(model.raw, tmp_value.int_, dst))
	return dst
end

local function model_getinfo(model, name)
	check(C.Highs_getInfoType(model.raw, name, tmp_value.int_))
	local ty = tmp_value.int_[0]
	if ty == kHighsInfoTypeInt64 then
		check(C.Highs_getInt64InfoValue(model.raw, name, tmp_value.i64))
		return tmp_value.i64[0]
	elseif ty == kHighsInfoTypeInt then
		check(C.Highs_getIntInfoValue(model.raw, name, tmp_value.int_))
		return tmp_value.int_[0]
	elseif ty == kHighsInfoTypeDouble then
		check(C.Highs_getDoubleInfoValue(model.raw, name, tmp_value.f64))
		return tmp_value.f64[0]
	end
end

local function model_isprimalfeasible(model)
	return model_getinfo(model, "primal_solution_status") == 2
end

local function model_isdualfeasible(model)
	return model_getinfo(model, "dual_solution_status") == 2
end

local highs_mt = {
	addvar            = model_addvar,
	newvar            = model_newvar,
	addconstr         = model_addconstr,
	newconstr         = model_newconstr,
	presolve          = model_presolve,
	optimize          = model_optimize,
	getsolution       = model_getsolution,
	setobjective      = model_setobjective,
	status            = model_status,
	set               = model_set,
	getdualray        = model_getdualray,
	getinfo           = model_getinfo,
	isprimalfeasible  = model_isprimalfeasible,
	isdualfeasible    = model_isdualfeasible
}
highs_mt.__index = highs_mt

local function create()
	return setmetatable({
		raw                = ffi.gc(C.Highs_create(), C.Highs_destroy),
		vars               = {},
		constrs            = {},
		nvar               = 0,
		nconstr            = 0,
		tmp_vec            = vec(),
		pending_col_n      = 0,
		pending_col_cap    = 0,
		pending_col_obj    = nil,
		pending_col_lb     = nil,
		pending_col_ub     = nil,
		pending_col_starts = nil,
		pending_cols       = vec(),
		pending_row_n      = 0,
		pending_row_cap    = 0,
		pending_row_lb     = nil,
		pending_row_ub     = nil,
		pending_row_starts = nil,
		pending_rows       = vec()
	}, highs_mt)
end

--------------------------------------------------------------------------------

return {
	create = create,
	vec    = vec
}
