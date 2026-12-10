--[[
	Runs lib/init.spec.lua under Lune, without Studio.

		lune run tests/lune.luau [filter]

	Provides the TestEZ subset the spec uses and stand-ins for the Roblox APIs Promise touches
	(RunService.Heartbeat, BindableEvent). Tests run one at a time, in order.
]]

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local task = require("@lune/task")

local filter = process.args[1]

local function newSignal()
	local connections = {}
	local signal = {}

	function signal:Connect(callback)
		local connection = { Connected = true }
		function connection.Disconnect()
			connection.Connected = false
			table.remove(connections, table.find(connections, connection))
		end
		connection.callback = callback
		table.insert(connections, connection)
		return connection
	end

	function signal:Wait()
		local thread = coroutine.running()
		local connection
		connection = signal:Connect(function(...)
			connection.Disconnect()
			task.spawn(thread, ...)
		end)
		return coroutine.yield()
	end

	local function fire(...)
		for _, connection in table.clone(connections) do
			if connection.Connected then
				task.spawn(connection.callback, ...)
			end
		end
	end

	return signal, fire
end

local heartbeat, fireHeartbeat = newSignal()
local lastBeat = os.clock()
task.spawn(function()
	while true do
		task.wait()
		local now = os.clock()
		fireHeartbeat(now - lastBeat)
		lastBeat = now
	end
end)

local Instance = {}
function Instance.new(className)
	assert(className == "BindableEvent", "only BindableEvent is stubbed")
	local event, fire = newSignal()
	return {
		Event = event,
		Fire = function(_, ...)
			fire(...)
		end,
		Destroy = function() end,
	}
end

local game = {
	GetService = function(_, name)
		assert(name == "RunService", "only RunService is stubbed")
		return { Heartbeat = heartbeat }
	end,
}

local function load(path, env)
	return luau.load(fs.readFile(path), {
		debugName = path,
		environment = setmetatable(env, { __index = _G }),
	})
end

local Promise = load("lib/init.lua", { game = game, task = task })()

local SCRIPT_PARENT = {}

-- TestEZ subset

local function fmt(value)
	return if type(value) == "string" then string.format("%q", value) else tostring(value)
end

local function newExpectation(value, negated)
	local expectation = {}

	local function check(passed, message)
		if passed == negated then
			error((if negated then "expected not: " else "expected: ") .. message, 3)
		end
	end

	function expectation.equal(other)
		check(value == other, string.format("%s == %s", fmt(value), fmt(other)))
	end
	function expectation.ok()
		-- TestEZ's ok means non-nil, so false passes.
		check(value ~= nil, fmt(value) .. " to be ok")
	end
	function expectation.a(typeName)
		check(typeof(value) == typeName, string.format("%s to be a %s", fmt(value), typeName))
	end
	function expectation.throw()
		check(not pcall(value), "function to throw")
	end

	return setmetatable(expectation, {
		__index = function(_, key)
			if key == "never" then
				return newExpectation(value, not negated)
			elseif key == "to" or key == "be" then
				return expectation
			end
			error("unsupported expectation: " .. tostring(key), 2)
		end,
	})
end

local tests = {}
local path = {}

local env = {
	game = game,
	task = task,
	Instance = Instance,
	script = { Parent = SCRIPT_PARENT },
	require = function(target)
		assert(target == SCRIPT_PARENT, "spec may only require script.Parent")
		return Promise
	end,
	expect = function(value)
		return newExpectation(value, false)
	end,
}

function env.describe(name, body)
	table.insert(path, name)
	body()
	table.remove(path)
end

local function addTest(skip)
	return function(name, body)
		table.insert(tests, { name = table.concat(path, " > ") .. " > " .. name, body = body, skip = skip })
	end
end
env.it = addTest(false)
env.itSKIP = addTest(true)

load("lib/init.spec.lua", env)()()

-- Named after TestEZ's runner because a stack trace test looks for that frame.
local function runPlanNode(test)
	return pcall(test.body)
end

local passed, failed, skipped = 0, 0, 0
for _, test in tests do
	if filter and not string.find(test.name, filter, 1, true) then
		continue
	end
	if test.skip then
		skipped += 1
		continue
	end

	local ok, err = runPlanNode(test)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. test.name .. "\n     " .. tostring(err))
	end
end

print(string.format("%d passed, %d failed, %d skipped", passed, failed, skipped))
process.exit(if failed > 0 then 1 else 0)
