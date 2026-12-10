return function()
	local Promise = require(script.Parent)
	Promise.TEST = true

	local timeDilationFactor = 1 / 50

	local function advanceTime(t)
		return task.wait(if t then t * timeDilationFactor else nil)
	end

	local oldDelay = Promise.delay
	Promise.delay = function(t)
		return oldDelay(if t then t * timeDilationFactor else nil)
	end

	local function pack(...)
		local len = select("#", ...)

		return len, { ... }
	end

	describe("Promise.Status", function()
		it("should error if indexing nil value", function()
			expect(function()
				local _ = Promise.Status.wrong
			end).to.throw()
		end)
	end)

	describe("Promise.Error", function()
		it("should fall back to placeholder text when given none", function()
			local err = Promise.Error.new({ kind = Promise.Error.Kind.TimedOut })

			expect(err.error).to.equal("[This error has no error text.]")
			expect(Promise.Error.new({ error = false }).error).to.equal("false")
		end)
	end)

	describe("Unhandled rejection signal", function()
		-- Using real time instead of our time simulation breaks this test because the tests run
		-- concurrently.
		itSKIP("should call unhandled rejection callbacks", function()
			local badPromise = Promise.new(function(_resolve, reject)
				reject(1, 2)
			end)

			local callCount = 0

			local function callback(promise, rejectionA, rejectionB)
				callCount += 1

				expect(promise).to.equal(badPromise)
				expect(rejectionA).to.equal(1)
				expect(rejectionB).to.equal(2)
			end

			local unregister = Promise.onUnhandledRejection(callback)

			advanceTime()

			expect(callCount).to.equal(1)

			unregister()

			Promise.new(function(_resolve, reject)
				reject(3, 4)
			end)

			advanceTime()

			expect(callCount).to.equal(1)
		end)
	end)

	describe("Promise.new", function()
		it("should instantiate with a callback", function()
			local promise = Promise.new(function() end)

			expect(promise).to.be.ok()
		end)

		it("should invoke the given callback with resolve and reject", function()
			local callCount = 0
			local resolveArg
			local rejectArg

			local promise = Promise.new(function(resolve, reject)
				callCount = callCount + 1
				resolveArg = resolve
				rejectArg = reject
			end)

			expect(promise).to.be.ok()

			expect(callCount).to.equal(1)
			expect(resolveArg).to.be.a("function")
			expect(rejectArg).to.be.a("function")
			expect(promise:getStatus()).to.equal(Promise.Status.Started)
		end)

		it("should resolve promises on resolve()", function()
			local callCount = 0

			local promise = Promise.new(function(resolve)
				callCount = callCount + 1
				resolve()
			end)

			expect(promise).to.be.ok()
			expect(callCount).to.equal(1)
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
		end)

		it("should reject promises on reject()", function()
			local callCount = 0

			local promise = Promise.new(function(resolve, reject)
				callCount = callCount + 1
				reject()
			end)

			expect(promise).to.be.ok()
			expect(callCount).to.equal(1)
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
		end)

		it("should reject on error in callback", function()
			local callCount = 0

			local promise = Promise.new(function()
				callCount = callCount + 1
				error("hahah")
			end)

			expect(promise).to.be.ok()
			expect(callCount).to.equal(1)
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(tostring(promise._values[1]):find("hahah")).to.be.ok()

			-- Loosely check for the pieces of the stack trace we expect
			expect(tostring(promise._values[1]):find("init.spec")).to.be.ok()
			expect(tostring(promise._values[1]):find("runExecutor")).to.be.ok()
		end)

		it("should work with C functions", function()
			expect(function()
				Promise.new(tick):andThen(tick)
			end).to.never.throw()
		end)

		it("should have a nice tostring", function()
			expect(tostring(Promise.resolve()):gmatch("Promise(Resolved)")).to.be.ok()
		end)

		it("should allow yielding", function()
			local bindable = Instance.new("BindableEvent")
			local promise = Promise.new(function(resolve)
				bindable.Event:Wait()
				resolve(5)
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			bindable:Fire()
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal(5)
		end)

		it("should preserve stack traces of resolve-chained promises", function()
			-- Varargs keep Luau's inliner from removing this frame from the trace.
			local function nestedCall(...)
				error(...)
			end

			local promise = Promise.new(function(resolve)
				resolve(Promise.new(function()
					nestedCall("sample text")
				end))
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)

			local trace = tostring(promise._values[1])
			expect(trace:find("sample text")).to.be.ok()
			expect(trace:find("nestedCall")).to.be.ok()
			expect(trace:find("runExecutor")).to.be.ok()
			expect(trace:find("runPlanNode")).to.be.ok()
			expect(
				trace:find("...Rejected because it was chained to the following Promise, which encountered an error:")
			).to.be.ok()
		end)

		it("should report errors from Promises with _error (< v2)", function()
			local oldPromise = Promise.reject()
			oldPromise._error = "Sample error"

			local newPromise = Promise.resolve():andThenReturn(oldPromise)

			expect(newPromise:getStatus()).to.equal(Promise.Status.Rejected)

			local trace = tostring(newPromise._values[1])
			expect(trace:find("Sample error")).to.be.ok()
			expect(
				trace:find("...Rejected because it was chained to the following Promise, which encountered an error:")
			).to.be.ok()
			expect(trace:find("%[No stack trace available")).to.be.ok()
		end)

		it("should allow callable tables", function()
			local promise = Promise.new(setmetatable({}, {
				__call = function(_, resolve)
					resolve(1)
				end,
			}))

			local called = false
			promise:andThen(setmetatable({}, {
				__call = function(_, var)
					expect(var).to.equal(1)
					called = true
				end,
			}))

			expect(called).to.equal(true)
		end)

		itSKIP("should close the thread after resolve", function()
			local count = 0
			Promise.new(function(resolve)
				count += 1
				resolve()
				Promise.delay(1):await()
				count += 1
			end)

			task.wait(1)

			expect(count).to.equal(1)
		end)
	end)

	describe("Promise.defer", function()
		it("should execute after the time event", function()
			local callCount = 0
			local promise = Promise.defer(function(resolve, reject, onCancel, nothing)
				expect(type(resolve)).to.equal("function")
				expect(type(reject)).to.equal("function")
				expect(type(onCancel)).to.equal("function")
				expect(type(nothing)).to.equal("nil")

				callCount = callCount + 1

				resolve("foo")
			end)

			expect(callCount).to.equal(0)
			expect(promise:getStatus()).to.equal(Promise.Status.Started)

			advanceTime()
			expect(callCount).to.equal(1)
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)

			advanceTime()
			expect(callCount).to.equal(1)
		end)

		it("should not run the executor if cancelled before it starts", function()
			local ran = false
			Promise.defer(function()
				ran = true
			end):cancel()

			advanceTime()

			expect(ran).to.equal(false)
		end)

		it("should stop the executor if cancelled while it is yielded", function()
			local finished = false
			local promise = Promise.defer(function()
				advanceTime(1)
				finished = true
			end)

			advanceTime()
			promise:cancel()
			advanceTime(2)

			expect(finished).to.equal(false)
		end)

		it("should stop the executor and call its own cancel hook", function()
			local hookCalled = false
			local finished = false
			local promise = Promise.defer(function(_, _, onCancel)
				onCancel(function()
					hookCalled = true
				end)
				advanceTime(1)
				finished = true
			end)

			advanceTime()
			promise:cancel()
			advanceTime(2)

			expect(hookCalled).to.equal(true)
			expect(finished).to.equal(false)
		end)

		it("should finish cancelling when cancelled from its own executor", function()
			local resumedAfterYield = false
			local promise
			promise = Promise.defer(function()
				promise:cancel()
				advanceTime()
				resumedAfterYield = true
			end)
			local finallyCalled = false
			promise:finally(function()
				finallyCalled = true
			end)

			advanceTime(2)

			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(finallyCalled).to.equal(true)
			expect(resumedAfterYield).to.equal(false)
		end)
	end)

	describe("Promise.delay", function()
		it("should schedule promise resolution", function()
			local promise = Promise.delay(1)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)

			advanceTime()
			expect(promise:getStatus()).to.equal(Promise.Status.Started)

			advanceTime(1)
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
		end)

		it("should allow for delays to be cancelled", function()
			local promise = Promise.delay(2)

			Promise.delay(1):andThen(function()
				promise:cancel()
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			advanceTime()
			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			advanceTime(1)
			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
			advanceTime(1)
		end)

		it("should cancel its timer when cancelled", function()
			-- The timer reads the time when it fires, so counting reads shows whether it fired.
			local oldGetTime = Promise._getTime
			local reads = 0
			Promise._getTime = function()
				reads += 1
				return oldGetTime()
			end

			local promise = Promise.delay(1)
			promise:cancel()
			advanceTime(2)
			Promise._getTime = oldGetTime

			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(reads).to.equal(1)
		end)
	end)

	describe("Promise:timeout", function()
		it("should reject with a TimedOut error naming the exact timeout", function()
			local promise = Promise.new(function() end):timeout(1.5)
			promise:catch(function() end)

			advanceTime(2)

			local err = promise._values[1]
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(Promise.Error.isKind(err, Promise.Error.Kind.TimedOut)).to.equal(true)
			expect(err.context:find("Timeout of 1.5 seconds exceeded", 1, true)).to.be.ok()
		end)
	end)

	describe("Promise.resolve", function()
		it("should immediately resolve with a value", function()
			local promise = Promise.resolve(5, 6)

			expect(promise).to.be.ok()
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal(5)
			expect(promise._values[2]).to.equal(6)
		end)

		it("should chain onto passed promises", function()
			local promise = Promise.resolve(Promise.new(function(_, reject)
				reject(7)
			end))

			expect(promise).to.be.ok()
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(promise._values[1]).to.equal(7)
		end)

		it("should adopt thenables that settle later", function()
			local settleLater = {}
			local function thenable(settle, value)
				return {
					andThen = function(_, onResolved, onRejected)
						table.insert(settleLater, function()
							(if settle == "resolve" then onResolved else onRejected)(value)
						end)
					end,
				}
			end

			local resolved = Promise.resolve(thenable("resolve", 42))
			local rejected = Promise.resolve(thenable("reject", "boom"))
			rejected:catch(function() end)

			expect(resolved:getStatus()).to.equal(Promise.Status.Started)
			expect(rejected:getStatus()).to.equal(Promise.Status.Started)

			for _, settle in settleLater do
				settle()
			end

			expect(resolved:getStatus()).to.equal(Promise.Status.Resolved)
			expect(resolved._values[1]).to.equal(42)
			expect(rejected:getStatus()).to.equal(Promise.Status.Rejected)
			expect(rejected._values[1]).to.equal("boom")
		end)

		it("should reject with the reason of a thenable that rejects immediately", function()
			local promise = Promise.resolve({
				andThen = function(_, _onResolved, onRejected)
					onRejected("boom")
				end,
			})
			promise:catch(function() end)

			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(promise._values[1]).to.equal("boom")
		end)

		it("should reject a promise resolved with itself or with a promise chained from it", function()
			local resolveSelf
			local selfResolved = Promise.new(function(resolve)
				resolveSelf = resolve
			end)
			resolveSelf(selfResolved)

			local resolveCycle
			local cycle = Promise.new(function(resolve)
				resolveCycle = resolve
			end)
			resolveCycle(cycle:andThen(function() end))

			for _, promise in { selfResolved, cycle } do
				promise:catch(function() end)
				expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
				expect(Promise.Error.isKind(promise._values[1], Promise.Error.Kind.ExecutionError)).to.equal(true)
			end
		end)

		it("should not treat a cancelled promise chained from it as a cycle", function()
			local resolve
			local promise = Promise.new(function(r)
				resolve = r
			end)
			promise:andThen(function() end)
			local cancelledChild = promise:andThen(function() end)
			cancelledChild:cancel()

			resolve(cancelledChild)

			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should only adopt cancellation from Promises a thenable's andThen returns", function()
			local onResolved
			local promise = Promise.resolve({
				andThen = function(_, resolve)
					onResolved = resolve
					return { andThen = function() end, _status = Promise.Status.Started }
				end,
			})

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			onResolved("value")
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal("value")

			local pending = Promise.new(function() end)
			local settledFirst = Promise.resolve({
				andThen = function(_, resolve)
					resolve("now")
					return pending
				end,
			})

			expect(settledFirst:getStatus()).to.equal(Promise.Status.Resolved)
			expect(next(pending._consumers)).to.equal(nil)
		end)

		it("should reject when a thenable's andThen throws", function()
			local promise = Promise.resolve({
				andThen = function()
					error("broken thenable", 0)
				end,
			})
			promise:catch(function() end)

			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(promise._values[1]).to.equal("broken thenable")
		end)
	end)

	describe("Promise.reject", function()
		it("should immediately reject with a value", function()
			local promise = Promise.reject(6, 7)

			expect(promise).to.be.ok()
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(promise._values[1]).to.equal(6)
			expect(promise._values[2]).to.equal(7)
		end)

		it("should pass a promise as-is as an error", function()
			local innerPromise = Promise.new(function(resolve)
				resolve(6)
			end)

			local promise = Promise.reject(innerPromise)

			expect(promise).to.be.ok()
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(promise._values[1]).to.equal(innerPromise)
		end)
	end)

	describe("Promise:andThen", function()
		it("should allow yielding", function()
			local bindable = Instance.new("BindableEvent")
			local promise = Promise.resolve():andThen(function()
				bindable.Event:Wait()
				return 5
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			bindable:Fire()
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal(5)
		end)

		it("should run andThens on a new thread", function()
			local bindable = Instance.new("BindableEvent")

			local resolve
			local parentPromise = Promise.new(function(_resolve)
				resolve = _resolve
			end)

			local deadlockedPromise = parentPromise:andThen(function()
				bindable.Event:Wait()
				return 5
			end)

			local successfulPromise = parentPromise:andThen(function()
				return "foo"
			end)

			expect(parentPromise:getStatus()).to.equal(Promise.Status.Started)
			resolve()
			expect(successfulPromise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(successfulPromise._values[1]).to.equal("foo")
			expect(deadlockedPromise:getStatus()).to.equal(Promise.Status.Started)
		end)

		it("should chain onto resolved promises", function()
			local args
			local argsLength
			local callCount = 0
			local badCallCount = 0

			local promise = Promise.resolve(5)

			local chained = promise:andThen(function(...)
				argsLength, args = pack(...)
				callCount = callCount + 1
			end, function()
				badCallCount = badCallCount + 1
			end)

			expect(badCallCount).to.equal(0)

			expect(callCount).to.equal(1)
			expect(argsLength).to.equal(1)
			expect(args[1]).to.equal(5)

			expect(promise).to.be.ok()
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal(5)

			expect(chained).to.be.ok()
			expect(chained).never.to.equal(promise)
			expect(chained:getStatus()).to.equal(Promise.Status.Resolved)
			expect(#chained._values).to.equal(0)
		end)

		it("should chain onto rejected promises", function()
			local args
			local argsLength
			local callCount = 0
			local badCallCount = 0

			local promise = Promise.reject(5)

			local chained = promise:andThen(function(...)
				badCallCount = badCallCount + 1
			end, function(...)
				argsLength, args = pack(...)
				callCount = callCount + 1
			end)

			expect(badCallCount).to.equal(0)

			expect(callCount).to.equal(1)
			expect(argsLength).to.equal(1)
			expect(args[1]).to.equal(5)

			expect(promise).to.be.ok()
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(promise._values[1]).to.equal(5)

			expect(chained).to.be.ok()
			expect(chained).never.to.equal(promise)
			expect(chained:getStatus()).to.equal(Promise.Status.Resolved)
			expect(#chained._values).to.equal(0)
		end)

		it("should reject on error in callback", function()
			local callCount = 0

			local promise = Promise.resolve(1):andThen(function()
				callCount = callCount + 1
				error("hahah")
			end)

			expect(promise).to.be.ok()
			expect(callCount).to.equal(1)
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(tostring(promise._values[1]):find("hahah")).to.be.ok()

			-- Loosely check for the pieces of the stack trace we expect
			expect(tostring(promise._values[1]):find("init.spec")).to.be.ok()
			expect(tostring(promise._values[1]):find("runExecutor")).to.be.ok()
		end)

		it("should chain onto asynchronously resolved promises", function()
			local args
			local argsLength
			local callCount = 0
			local badCallCount = 0

			local startResolution
			local promise = Promise.new(function(resolve)
				startResolution = resolve
			end)

			local chained = promise:andThen(function(...)
				args = { ... }
				argsLength = select("#", ...)
				callCount = callCount + 1
			end, function()
				badCallCount = badCallCount + 1
			end)

			expect(callCount).to.equal(0)
			expect(badCallCount).to.equal(0)

			startResolution(6)

			expect(badCallCount).to.equal(0)

			expect(callCount).to.equal(1)
			expect(argsLength).to.equal(1)
			expect(args[1]).to.equal(6)

			expect(promise).to.be.ok()
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal(6)

			expect(chained).to.be.ok()
			expect(chained).never.to.equal(promise)
			expect(chained:getStatus()).to.equal(Promise.Status.Resolved)
			expect(#chained._values).to.equal(0)
		end)

		it("should chain onto asynchronously rejected promises", function()
			local args
			local argsLength
			local callCount = 0
			local badCallCount = 0

			local startResolution
			local promise = Promise.new(function(_, reject)
				startResolution = reject
			end)

			local chained = promise:andThen(function()
				badCallCount = badCallCount + 1
			end, function(...)
				args = { ... }
				argsLength = select("#", ...)
				callCount = callCount + 1
			end)

			expect(callCount).to.equal(0)
			expect(badCallCount).to.equal(0)

			startResolution(6)

			expect(badCallCount).to.equal(0)

			expect(callCount).to.equal(1)
			expect(argsLength).to.equal(1)
			expect(args[1]).to.equal(6)

			expect(promise).to.be.ok()
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(promise._values[1]).to.equal(6)

			expect(chained).to.be.ok()
			expect(chained).never.to.equal(promise)
			expect(chained:getStatus()).to.equal(Promise.Status.Resolved)
			expect(#chained._values).to.equal(0)
		end)

		it("should propagate errors through multiple levels", function()
			local x, y, z
			Promise.new(function(resolve, reject)
				reject(1, 2, 3)
			end)
				:andThen(function() end)
				:catch(function(a, b, c)
					x, y, z = a, b, c
				end)

			expect(x).to.equal(1)
			expect(y).to.equal(2)
			expect(z).to.equal(3)
		end)

		it("should not call queued callbacks from a cancelled sub-promise", function()
			local resolve
			local count = 0

			local root = Promise.new(function(r)
				resolve = r
			end)

			root:andThen(function()
				count += 1
			end)

			root
				:andThen(function()
					count += 1
				end)
				:cancel()

			resolve("foo")

			expect(count).to.equal(1)
		end)

		it("should settle other consumers when one of their callbacks errors", function()
			for _, rejects in { false, true } do
				local settle
				local parent = Promise.new(function(resolve, reject)
					settle = if rejects then reject else resolve
				end)

				-- Stands in for any internal failure while settling one consumer.
				local queue = if rejects then parent._queuedReject else parent._queuedResolve
				table.insert(queue, function()
					error("consumer failed")
				end)

				local function returnOk()
					return "ok"
				end
				local sibling = if rejects then parent:catch(returnOk) else parent:andThen(returnOk)
				local finallyCalled = false
				parent:finally(function()
					finallyCalled = true
				end)

				expect(function()
					settle()
				end).never.to.throw()
				expect(sibling:getStatus()).to.equal(Promise.Status.Resolved)
				expect(sibling._values[1]).to.equal("ok")
				expect(finallyCalled).to.equal(true)
			end
		end)

		it("should settle chains too long to settle in one stack", function()
			local resolve
			local promise = Promise.new(function(r)
				resolve = r
			end)
			for _ = 1, 1000 do
				promise = promise:andThen(function(value)
					return value + 1
				end)
			end

			resolve(0)

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal(1000)
		end)

		it("should settle long chains of promises returned from handlers", function()
			local function count(n)
				if n == 0 then
					return Promise.resolve("done")
				end
				return Promise.resolve():andThen(function()
					return count(n - 1)
				end)
			end

			local promise = count(1000)

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal("done")
		end)

		it("should settle long chains of awaiting threads", function()
			local promises, resolvers = {}, {}
			for i = 1, 400 do
				promises[i] = Promise.new(function(resolve)
					resolvers[i] = resolve
				end)
			end
			for i = 1, 399 do
				task.spawn(function()
					local _, value = promises[i]:await()
					resolvers[i + 1](value + 1)
				end)
			end

			resolvers[1](1)

			expect(promises[400]:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promises[400]._values[1]).to.equal(400)
		end)

		it("should keep settling synchronously inside chains of ordinary length", function()
			local resolve
			local promise = Promise.new(function(r)
				resolve = r
			end)
			local settledImmediately = true
			for _ = 1, 140 do
				promise = promise:andThen(function()
					if Promise.resolve():getStatus() ~= Promise.Status.Resolved then
						settledImmediately = false
					end
				end)
			end

			resolve()

			expect(settledImmediately).to.equal(true)
		end)
	end)

	describe("Promise:cancel", function()
		it("should mark promises as cancelled and not resolve or reject them", function()
			local callCount = 0
			local finallyCallCount = 0
			local promise = Promise.new(function() end)
				:andThen(function()
					callCount = callCount + 1
				end)
				:finally(function()
					finallyCallCount = finallyCallCount + 1
				end)

			promise:cancel()
			promise:cancel() -- Twice to check call counts

			expect(callCount).to.equal(0)
			expect(finallyCallCount).to.equal(1)
			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should call the cancellation hook once", function()
			local callCount = 0

			local promise = Promise.new(function(resolve, reject, onCancel)
				onCancel(function()
					callCount = callCount + 1
				end)
			end)

			promise:cancel()
			promise:cancel() -- Twice to check call count

			expect(callCount).to.equal(1)
		end)

		it("should cancel a Promise when other code stops its executor thread", function()
			-- coroutine.finally is Roblox-only; elsewhere a stopped executor still leaves its Promise pending.
			if not coroutine.finally then
				return
			end

			for _, stop in { task.cancel, coroutine.close } do
				local thread
				local hookCalls = 0
				local promise = Promise.new(function(_, _, onCancel)
					onCancel(function()
						hookCalls += 1
					end)
					thread = coroutine.running()
					coroutine.yield()
				end)
				local consumer = promise:andThen(function() end)

				stop(thread)

				expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
				expect(consumer:getStatus()).to.equal(Promise.Status.Cancelled)
				expect(hookCalls).to.equal(1)
			end

			local deferredThread
			local deferred = Promise.defer(function()
				deferredThread = coroutine.running()
				coroutine.yield()
			end)
			advanceTime()

			task.cancel(deferredThread)

			expect(deferred:getStatus()).to.equal(Promise.Status.Cancelled)

			-- Stopped while a thenable's andThen yields, before it has subscribed.
			local adoptingThread
			local thenable = {
				andThen = function()
					coroutine.yield()
				end,
			}
			local adopting = Promise.new(function(resolve)
				adoptingThread = coroutine.running()
				resolve(thenable)
			end)

			task.cancel(adoptingThread)

			expect(adopting:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should leave a Promise waiting on another when its executor thread is stopped", function()
			if not coroutine.finally then
				return
			end

			local thread
			local inner = Promise.new(function() end)
			local promise = Promise.new(function(resolve)
				thread = coroutine.running()
				resolve(inner)
				coroutine.yield()
			end)

			task.cancel(thread)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			expect(inner:getStatus()).to.equal(Promise.Status.Started)
		end)

		it("should propagate cancellations", function()
			local promise = Promise.new(function() end)

			local consumer1 = promise:andThen()
			local consumer2 = promise:andThen()

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			expect(consumer1:getStatus()).to.equal(Promise.Status.Started)
			expect(consumer2:getStatus()).to.equal(Promise.Status.Started)

			consumer1:cancel()

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			expect(consumer1:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(consumer2:getStatus()).to.equal(Promise.Status.Started)

			consumer2:cancel()

			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(consumer1:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(consumer2:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should affect downstream promises", function()
			local promise = Promise.new(function() end)
			local consumer = promise:andThen()

			promise:cancel()

			expect(consumer:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should not run handlers of a consumer cancelled while its parent settles", function()
			for _, rejects in { false, true } do
				local settle
				local parent = Promise.new(function(resolve, reject)
					settle = if rejects then reject else resolve
				end)

				local handlerCalled = false
				local sibling
				local function cancelSibling()
					sibling:cancel()
				end
				local function handler()
					handlerCalled = true
				end

				if rejects then
					parent:catch(cancelSibling)
					sibling = parent:catch(handler)
				else
					parent:andThen(cancelSibling)
					sibling = parent:andThen(handler)
				end

				settle()

				expect(sibling:getStatus()).to.equal(Promise.Status.Cancelled)
				expect(handlerCalled).to.equal(false)
			end
		end)

		it("should track consumers", function()
			local pending = Promise.new(function() end)
			local p0 = Promise.resolve()
			local p1 = p0:andThen(function()
				return pending
			end)
			local p2 = Promise.new(function(resolve)
				resolve(p1)
			end)
			local p3 = p2:andThen(function() end)

			expect(p1._parent).to.never.equal(p0)
			expect(p2._parent).to.never.equal(p1)
			expect(p2._consumers[p3]).to.be.ok()
			expect(p3._parent).to.equal(p2)
		end)

		it("should cancel resolved pending promises", function()
			local p1 = Promise.new(function() end)

			local p2 = Promise.new(function(resolve)
				resolve(p1)
			end):finally(function() end)

			p2:cancel()

			expect(p1._status).to.equal(Promise.Status.Cancelled)
			expect(p2._status).to.equal(Promise.Status.Cancelled)
		end)

		it("should not cancel a promise passed to resolve after settling", function()
			for _, settle in { "resolve", "reject" } do
				local shared = Promise.new(function() end)

				local promise = Promise.new(function(resolve, reject)
					if settle == "resolve" then
						resolve("first")
					else
						reject("first")
					end
					resolve(shared)
				end)
				promise:catch(function() end)

				expect(shared:getStatus()).to.equal(Promise.Status.Started)
			end

			local resolveAgain
			Promise.new(function(resolve)
				resolveAgain = resolve
				resolve("first")
			end)
			expect(function()
				resolveAgain({ andThen = function() end })
			end).never.to.throw()
		end)

		it("should close the promise thread", function()
			local count = 0
			local promise = Promise.new(function()
				count += 1
				Promise.delay(1):await()
				count += 1
			end)

			promise:cancel()
			advanceTime(2)

			expect(count).to.equal(1)
		end)

		it("should finish cancelling when called from its own executor", function()
			local reachedYield = false
			local resumedAfterYield = false
			local promise
			promise = Promise.new(function()
				advanceTime()
				promise:cancel()
				reachedYield = true
				advanceTime()
				resumedAfterYield = true
			end)

			local consumer = promise:andThen(function() end)
			local finallyStatus
			promise:finally(function(status)
				finallyStatus = status
			end)

			advanceTime(2)

			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(consumer:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(finallyStatus).to.equal(Promise.Status.Cancelled)
			expect(reachedYield).to.equal(true)
			expect(resumedAfterYield).to.equal(false)
		end)

		it("should finish cancelling when Promise.each is cancelled from its predicate", function()
			local finallyCalled = false
			local promise
			promise = Promise.each({ 1, 2, 3 }, function(value)
				advanceTime()
				if value == 2 then
					promise:cancel()
				end
			end)
			promise:finally(function()
				finallyCalled = true
			end)

			advanceTime(2)

			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(finallyCalled).to.equal(true)
		end)
	end)

	describe("Promise:finally", function()
		it("should be called upon resolve, reject, or cancel", function()
			local callCount = 0

			local function finally()
				callCount = callCount + 1
			end

			-- Resolved promise
			Promise.new(function(resolve, reject)
				resolve()
			end):finally(finally)

			-- Chained promise
			Promise.resolve():andThen(function() end):finally(finally):finally(finally)

			-- Rejected promise
			Promise.reject():finally(finally)

			local cancelledPromise = Promise.new(function() end):finally(finally)
			cancelledPromise:cancel()

			expect(callCount).to.equal(5)
		end)

		it("should not forward return values", function()
			local value

			Promise.resolve(2)
				:finally(function()
					return 1
				end)
				:andThen(function(v)
					value = v
				end)

			expect(value).to.equal(2)
		end)

		it("should not consume rejections", function()
			local catchRan = false
			local thenRan = false
			Promise.reject(5)
				:finally(function()
					return 42
				end)
				:andThen(function()
					thenRan = true
				end)
				:catch(function(value)
					catchRan = true
					expect(value).to.equal(5)
				end)

			expect(catchRan).to.equal(true)
			expect(thenRan).to.equal(false)
		end)

		it("should wait for returned promises", function()
			local resolve
			local promise = Promise.reject("foo"):finally(function()
				return Promise.new(function(r)
					resolve = r
				end)
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)

			resolve()

			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			local _, value = promise:_unwrap()
			expect(value).to.equal("foo")
		end)

		it("should reject with a returned rejected promise's value", function()
			local reject
			local promise = Promise.reject("foo"):finally(function()
				return Promise.new(function(_, r)
					reject = r
				end)
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)

			reject("bar")

			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			local _, value = promise:_unwrap()
			expect(value).to.equal("bar")
		end)

		it("should reject when handler errors", function()
			local errorValue = {}
			local promise = Promise.reject("bar"):finally(function()
				error(errorValue)
			end)

			local ok, value = promise:_unwrap()

			expect(ok).to.equal(false)
			expect(value).to.equal(errorValue)
		end)

		it("should not prevent cancellation", function()
			local promise = Promise.new(function() end)

			local finallyRan = false
			promise:finally(function()
				finallyRan = true
			end)

			local consumer = promise:andThen(function() end)

			consumer:cancel()

			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(finallyRan).to.equal(true)
		end)

		it("should propagate cancellation downwards", function()
			local finallyRan = false
			local andThenRan = false
			local root = Promise.new(function() end)

			local consumer = root:finally(function()
				finallyRan = true
			end)

			root:cancel()

			expect(root:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(consumer:getStatus()).to.equal(Promise.Status.Cancelled)

			expect(finallyRan).to.equal(true)
			expect(andThenRan).to.equal(false)
		end)

		it("should propagate cancellation upwards", function()
			local finallyRan = false
			local andThenRan = false
			local root = Promise.new(function() end)

			local consumer = root:finally(function()
				finallyRan = true
			end)

			consumer:cancel()

			expect(root:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(consumer:getStatus()).to.equal(Promise.Status.Cancelled)

			expect(finallyRan).to.equal(true)
			expect(andThenRan).to.equal(false)
		end)

		it("should cancel returned promise if cancelled", function()
			local internal = Promise.new(function() end)

			local promise = Promise.resolve():finally(function()
				return internal
			end)

			promise:cancel()

			expect(internal:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should still run the handler of a cancelled finally promise, and cancel what it returns", function()
			local resolve
			local parent = Promise.new(function(r)
				resolve = r
			end)
			parent:andThen(function() end)

			local handlerCalled = false
			local returned = Promise.new(function() end)
			local finallyPromise = parent:finally(function()
				handlerCalled = true
				return returned
			end)
			finallyPromise:cancel()

			resolve()

			expect(parent:getStatus()).to.equal(Promise.Status.Resolved)
			expect(handlerCalled).to.equal(true)
			expect(returned:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should pass the parent's result through when called without a handler", function()
			local resolved = Promise.resolve("value"):finally()
			local rejected = Promise.reject("error"):finally()
			rejected:catch(function() end)

			local cancelledParent = Promise.new(function() end)
			local cancelled = cancelledParent:finally()
			cancelledParent:cancel()

			expect(resolved:getStatus()).to.equal(Promise.Status.Resolved)
			expect(resolved._values[1]).to.equal("value")
			expect(rejected:getStatus()).to.equal(Promise.Status.Rejected)
			expect(rejected._values[1]).to.equal("error")
			expect(cancelled:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should settle finallyReturn with the parent's result, not the given values", function()
			local promise = Promise.resolve("original"):finallyReturn("other")

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal("original")
		end)
	end)

	describe("Promise.all", function()
		it("should error if given something other than a table", function()
			expect(function()
				Promise.all(1)
			end).to.throw()
		end)

		it("should resolve instantly with an empty table if given no promises", function()
			local promise = Promise.all({})
			local success, value = promise:_unwrap()

			expect(success).to.equal(true)
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(value).to.be.a("table")
			expect(next(value)).to.equal(nil)
		end)

		it("should error if given non-promise values", function()
			expect(function()
				Promise.all({ {}, {}, {} })
			end).to.throw()
		end)

		it("should wait for all promises to be resolved and return their values", function()
			local resolveFunctions = {}

			local testValuesLength, testValues = pack(1, "A string", nil, false)

			local promises = {}

			for i = 1, testValuesLength do
				promises[i] = Promise.new(function(resolve)
					resolveFunctions[i] = { resolve, testValues[i] }
				end)
			end

			local combinedPromise = Promise.all(promises)

			for _, resolve in ipairs(resolveFunctions) do
				expect(combinedPromise:getStatus()).to.equal(Promise.Status.Started)
				resolve[1](resolve[2])
			end

			local resultLength, result = pack(combinedPromise:_unwrap())
			local success, resolved = unpack(result, 1, resultLength)

			expect(resultLength).to.equal(2)
			expect(success).to.equal(true)
			expect(resolved).to.be.a("table")
			expect(#resolved).to.equal(#promises)

			for i = 1, testValuesLength do
				expect(resolved[i]).to.equal(testValues[i])
			end
		end)

		it("should reject if any individual promise rejected", function()
			local rejectA
			local resolveB

			local a = Promise.new(function(_, reject)
				rejectA = reject
			end)

			local b = Promise.new(function(resolve)
				resolveB = resolve
			end)

			local combinedPromise = Promise.all({ a, b })

			expect(combinedPromise:getStatus()).to.equal(Promise.Status.Started)

			rejectA("baz", "qux")
			resolveB("foo", "bar")

			local resultLength, result = pack(combinedPromise:_unwrap())
			local success, first, second = unpack(result, 1, resultLength)

			expect(resultLength).to.equal(3)
			expect(success).to.equal(false)
			expect(first).to.equal("baz")
			expect(second).to.equal("qux")
			expect(b:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should not resolve if resolved after rejecting", function()
			local rejectA
			local resolveB

			local a = Promise.new(function(_, reject)
				rejectA = reject
			end)

			local b = Promise.new(function(resolve)
				resolveB = resolve
			end)

			local combinedPromise = Promise.all({ a, b })

			expect(combinedPromise:getStatus()).to.equal(Promise.Status.Started)

			rejectA("baz", "qux")
			resolveB("foo", "bar")

			local resultLength, result = pack(combinedPromise:_unwrap())
			local success, first, second = unpack(result, 1, resultLength)

			expect(resultLength).to.equal(3)
			expect(success).to.equal(false)
			expect(first).to.equal("baz")
			expect(second).to.equal("qux")
		end)

		it("should only reject once", function()
			local rejectA
			local rejectB

			local a = Promise.new(function(_, reject)
				rejectA = reject
			end)

			local b = Promise.new(function(_, reject)
				rejectB = reject
			end)

			local combinedPromise = Promise.all({ a, b })

			expect(combinedPromise:getStatus()).to.equal(Promise.Status.Started)

			rejectA("foo", "bar")

			expect(combinedPromise:getStatus()).to.equal(Promise.Status.Rejected)

			rejectB("baz", "qux")

			local resultLength, result = pack(combinedPromise:_unwrap())
			local success, first, second = unpack(result, 1, resultLength)

			expect(resultLength).to.equal(3)
			expect(success).to.equal(false)
			expect(first).to.equal("foo")
			expect(second).to.equal("bar")
		end)

		it("should error if a non-array table is passed in", function()
			local ok, err = pcall(function()
				Promise.all(Promise.new(function() end))
			end)

			expect(ok).to.be.ok()
			expect(err:find("Non%-promise")).to.be.ok()
		end)

		it("should cancel pending promises if one rejects", function()
			local p = Promise.new(function() end)
			expect(Promise.all({
				Promise.resolve(),
				Promise.reject(),
				p,
			}):getStatus()).to.equal(Promise.Status.Rejected)
			expect(p:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should cancel promises if it is cancelled", function()
			local p = Promise.new(function() end)
			p:andThen(function() end)

			local promises = {
				Promise.new(function() end),
				Promise.new(function() end),
				p,
			}

			Promise.all(promises):cancel()

			expect(promises[1]:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(promises[2]:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(promises[3]:getStatus()).to.equal(Promise.Status.Started)
		end)

		it("should reject if an input is or becomes cancelled", function()
			local alreadyCancelled = Promise.new(function() end)
			alreadyCancelled:cancel()
			local cancelledLater = Promise.new(function() end)
			local pending = Promise.new(function() end)

			local first = Promise.all({ alreadyCancelled, Promise.resolve() })
			local second = Promise.all({ cancelledLater, pending })
			first:catch(function() end)
			second:catch(function() end)

			expect(second:getStatus()).to.equal(Promise.Status.Started)
			cancelledLater:cancel()

			for _, promise in { first, second } do
				expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
				expect(Promise.Error.isKind(promise._values[1], Promise.Error.Kind.AlreadyCancelled)).to.equal(true)
			end
			expect(pending:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should notice cancellation of a Promise from another copy of the library", function()
			-- Stands in for a second copy: same internals, different metatable, and its andThen returns its own kind.
			local OtherCopy = {}
			OtherCopy.__index = setmetatable({
				andThen = function(self, ...)
					return setmetatable(Promise.prototype.andThen(self, ...), OtherCopy)
				end,
			}, { __index = Promise.prototype })

			local input = setmetatable(Promise.new(function() end), OtherCopy)
			local promise = Promise.all({ input })
			promise:catch(function() end)

			input:cancel()

			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
		end)
	end)

	describe("Promise.fold", function()
		it("should return the initial value in a promise when the list is empty", function()
			local initialValue = {}
			local result = Promise.fold({}, function()
				error("should not be called")
			end, initialValue)

			expect(Promise.is(result)).to.equal(true)
			expect(result:getStatus()).to.equal(Promise.Status.Resolved)
			expect(result:expect()).to.equal(initialValue)
		end)

		it("should accept promises in the list", function()
			local resolve

			local sum = Promise.fold({ Promise.new(function(r)
				resolve = r
			end), 2, 3 }, function(sum, element)
				return sum + element
			end, 0)

			resolve(1)

			expect(Promise.is(sum)).to.equal(true)
			expect(sum:getStatus()).to.equal(Promise.Status.Resolved)
			expect(sum:expect()).to.equal(6)
		end)

		it("should always return a promise even if the list or reducer don't use them", function()
			local sum = Promise.fold({ 1, 2, 3 }, function(sum, element, index)
				if index == 2 then
					return Promise.delay(1):andThenReturn(sum + element)
				else
					return sum + element
				end
			end, 0)
			expect(Promise.is(sum)).to.equal(true)
			expect(sum:getStatus()).to.equal(Promise.Status.Started)
			advanceTime(2)
			expect(sum:getStatus()).to.equal(Promise.Status.Resolved)
			expect(sum:expect()).to.equal(6)
		end)

		it("should return the first rejected promise", function()
			local errorMessage = "foo"
			local sum = Promise.fold({ 1, 2, 3 }, function(sum, element, index)
				if index == 2 then
					return Promise.reject(errorMessage)
				else
					return sum + element
				end
			end, 0)
			expect(Promise.is(sum)).to.equal(true)
			local status, rejection = sum:awaitStatus()
			expect(status).to.equal(Promise.Status.Rejected)
			expect(rejection).to.equal(errorMessage)
		end)

		it("should return the first canceled promise", function()
			local secondPromise
			local sum = Promise.fold({ 1, 2, 3 }, function(sum, element, index)
				if index == 1 then
					return sum + element
				elseif index == 2 then
					secondPromise = Promise.delay(1):andThenReturn(sum + element)
					return secondPromise
				else
					error("this should not run if the promise is cancelled")
				end
			end, 0)
			expect(Promise.is(sum)).to.equal(true)
			expect(sum:getStatus()).to.equal(Promise.Status.Started)
			secondPromise:cancel()
			expect(sum:getStatus()).to.equal(Promise.Status.Cancelled)
		end)
	end)

	describe("Promise.race", function()
		it("should resolve with the first settled value", function()
			local promise = Promise.race({
				Promise.resolve(1),
				Promise.resolve(2),
			}):andThen(function(value)
				expect(value).to.equal(1)
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
		end)

		it("should cancel other promises", function()
			local promise = Promise.new(function() end)
			promise:andThen(function() end)
			local promises = {
				promise,
				Promise.new(function() end),
				Promise.new(function(resolve)
					resolve(2)
				end),
			}

			local promise = Promise.race(promises)

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal(2)
			expect(promises[1]:getStatus()).to.equal(Promise.Status.Started)
			expect(promises[2]:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(promises[3]:getStatus()).to.equal(Promise.Status.Resolved)

			local p = Promise.new(function() end)
			expect(Promise.race({
				Promise.reject(),
				Promise.resolve(),
				p,
			}):getStatus()).to.equal(Promise.Status.Rejected)
			expect(p:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should error if a non-array table is passed in", function()
			local ok, err = pcall(function()
				Promise.race(Promise.new(function() end))
			end)

			expect(ok).to.be.ok()
			expect(err:find("Non%-promise")).to.be.ok()
		end)

		it("should cancel promises if it is cancelled", function()
			local p = Promise.new(function() end)
			p:andThen(function() end)

			local promises = {
				Promise.new(function() end),
				Promise.new(function() end),
				p,
			}

			Promise.race(promises):cancel()

			expect(promises[1]:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(promises[2]:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(promises[3]:getStatus()).to.equal(Promise.Status.Started)
		end)

		it("should keep racing while an input is left, and reject once all are cancelled", function()
			local a = Promise.new(function() end)
			local resolveB
			local b = Promise.new(function(resolve)
				resolveB = resolve
			end)
			local won = Promise.race({ a, b })

			a:cancel()
			expect(won:getStatus()).to.equal(Promise.Status.Started)
			resolveB("b")
			expect(won:getStatus()).to.equal(Promise.Status.Resolved)
			expect(won._values[1]).to.equal("b")

			local c = Promise.new(function() end)
			local d = Promise.new(function() end)
			local lost = Promise.race({ c, d })
			lost:catch(function() end)

			c:cancel()
			d:cancel()

			expect(lost:getStatus()).to.equal(Promise.Status.Rejected)
			expect(Promise.Error.isKind(lost._values[1], Promise.Error.Kind.AlreadyCancelled)).to.equal(true)
		end)
	end)

	describe("Promise.promisify", function()
		it("should wrap functions", function()
			local function test(n)
				return n + 1
			end

			local promisified = Promise.promisify(test)
			local promise = promisified(1)
			local success, result = promise:_unwrap()

			expect(success).to.equal(true)
			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(result).to.equal(2)
		end)

		it("should catch errors after a yield", function()
			local bindable = Instance.new("BindableEvent")
			local test = Promise.promisify(function()
				bindable.Event:Wait()
				error("errortext")
			end)

			local promise = test()

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			bindable:Fire()
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(tostring(promise._values[1]):find("errortext")).to.be.ok()
		end)
	end)

	describe("Promise.tap", function()
		it("should thread through values", function()
			local first, second

			Promise.resolve(1)
				:andThen(function(v)
					return v + 1
				end)
				:tap(function(v)
					first = v
					return v + 1
				end)
				:andThen(function(v)
					second = v
				end)

			expect(first).to.equal(2)
			expect(second).to.equal(2)
		end)

		it("should chain onto promises", function()
			local resolveInner, finalValue

			local promise = Promise.resolve(1)
				:tap(function()
					return Promise.new(function(resolve)
						resolveInner = resolve
					end)
				end)
				:andThen(function(v)
					finalValue = v
				end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			expect(finalValue).to.never.be.ok()

			resolveInner(1)

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(finalValue).to.equal(1)
		end)
	end)

	describe("Promise.try", function()
		it("should catch synchronous errors", function()
			local errorText
			Promise.try(function()
				error("errortext")
			end):catch(function(e)
				errorText = tostring(e)
			end)

			expect(errorText:find("errortext")).to.be.ok()
		end)

		it("should reject with error objects", function()
			local object = {}
			local success, value = Promise.try(function()
				error(object)
			end):_unwrap()

			expect(success).to.equal(false)
			expect(value).to.equal(object)
		end)

		it("should catch asynchronous errors", function()
			local bindable = Instance.new("BindableEvent")
			local promise = Promise.try(function()
				bindable.Event:Wait()
				error("errortext")
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			bindable:Fire()
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(tostring(promise._values[1]):find("errortext")).to.be.ok()
		end)
	end)

	describe("Promise:andThenReturn", function()
		it("should return the given values", function()
			local value1, value2

			Promise.resolve():andThenReturn(1, 2):andThen(function(one, two)
				value1 = one
				value2 = two
			end)

			expect(value1).to.equal(1)
			expect(value2).to.equal(2)
		end)
	end)

	describe("Promise:andThenCall", function()
		it("should call the given function with arguments", function()
			local value1, value2
			Promise.resolve():andThenCall(function(a, b)
				value1 = a
				value2 = b
			end, 3, 4)

			expect(value1).to.equal(3)
			expect(value2).to.equal(4)
		end)
	end)

	describe("Promise.some", function()
		it("should resolve once the goal is reached", function()
			local p = Promise.some({
				Promise.resolve(1),
				Promise.reject(),
				Promise.resolve(2),
			}, 2)
			expect(p:getStatus()).to.equal(Promise.Status.Resolved)
			expect(p._values[1][1]).to.equal(1)
			expect(p._values[1][2]).to.equal(2)
		end)

		it("should error if the goal can't be reached", function()
			expect(Promise.some({
				Promise.resolve(),
				Promise.reject(),
			}, 2):getStatus()).to.equal(Promise.Status.Rejected)

			local reject
			local p = Promise.some({
				Promise.resolve(),
				Promise.new(function(_, r)
					reject = r
				end),
			}, 2)

			expect(p:getStatus()).to.equal(Promise.Status.Started)
			reject("foo")
			expect(p:getStatus()).to.equal(Promise.Status.Rejected)
			expect(p._values[1]).to.equal("foo")
		end)

		it("should cancel pending Promises once the goal is reached", function()
			local resolve
			local pending1 = Promise.new(function() end)
			local pending2 = Promise.new(function(r)
				resolve = r
			end)

			local some = Promise.some({
				pending1,
				pending2,
				Promise.resolve(),
			}, 2)

			expect(some:getStatus()).to.equal(Promise.Status.Started)
			expect(pending1:getStatus()).to.equal(Promise.Status.Started)
			expect(pending2:getStatus()).to.equal(Promise.Status.Started)

			resolve()

			expect(some:getStatus()).to.equal(Promise.Status.Resolved)
			expect(pending1:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(pending2:getStatus()).to.equal(Promise.Status.Resolved)
		end)

		it("should error if passed a non-number", function()
			expect(function()
				Promise.some({}, "non-number")
			end).to.throw()
		end)

		it("should return an empty array if amount is 0", function()
			local p = Promise.some({
				Promise.resolve(2),
			}, 0)

			expect(p:getStatus()).to.equal(Promise.Status.Resolved)
			expect(#p._values[1]).to.equal(0)
		end)

		it("should not return extra values", function()
			local p = Promise.some({
				Promise.resolve(1),
				Promise.resolve(2),
				Promise.resolve(3),
				Promise.resolve(4),
			}, 2)

			expect(p:getStatus()).to.equal(Promise.Status.Resolved)
			expect(#p._values[1]).to.equal(2)
			expect(p._values[1][1]).to.equal(1)
			expect(p._values[1][2]).to.equal(2)
		end)

		it("should cancel promises if it is cancelled", function()
			local p = Promise.new(function() end)
			p:andThen(function() end)

			local promises = {
				Promise.new(function() end),
				Promise.new(function() end),
				p,
			}

			Promise.some(promises, 3):cancel()

			expect(promises[1]:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(promises[2]:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(promises[3]:getStatus()).to.equal(Promise.Status.Started)
		end)

		it("should reject if count is more than the number of promises", function()
			local tooMany = Promise.some({ Promise.resolve(1) }, 2)
			local empty = Promise.some({}, 1)
			tooMany:catch(function() end)
			empty:catch(function() end)

			expect(tooMany:getStatus()).to.equal(Promise.Status.Rejected)
			expect(empty:getStatus()).to.equal(Promise.Status.Rejected)
			expect(Promise.some({}, 0):getStatus()).to.equal(Promise.Status.Resolved)
		end)

		it("should still handle and cancel its inputs when count can't be reached", function()
			local reason = "input of an impossible some"
			local unhandledCount = 0
			local unregister = Promise.onUnhandledRejection(function(_, value)
				if value == reason then
					unhandledCount += 1
				end
			end)

			local rejectLater
			local rejectsLater = Promise.new(function(_, reject)
				rejectLater = reject
			end)
			local pending = Promise.new(function() end)
			Promise.some({ rejectsLater, pending }, 3):catch(function() end)

			rejectLater(reason)
			advanceTime()
			unregister()

			expect(unhandledCount).to.equal(0)
			expect(pending:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		describe("Promise.any", function()
			it("should return the value directly", function()
				local p = Promise.any({
					Promise.reject(),
					Promise.reject(),
					Promise.resolve(1),
				})

				expect(p:getStatus()).to.equal(Promise.Status.Resolved)
				expect(p._values[1]).to.equal(1)
			end)

			it("should error if all are rejected", function()
				expect(Promise.any({
					Promise.reject(),
					Promise.reject(),
					Promise.reject(),
				}):getStatus()).to.equal(Promise.Status.Rejected)
			end)

			it("should reject an empty list", function()
				local p = Promise.any({})
				p:catch(function() end)

				expect(p:getStatus()).to.equal(Promise.Status.Rejected)
			end)

			it("should count cancelled inputs as failures", function()
				local pending = Promise.new(function() end)
				local p = Promise.any({ Promise.reject(), pending })
				p:catch(function() end)

				expect(p:getStatus()).to.equal(Promise.Status.Started)
				pending:cancel()
				expect(p:getStatus()).to.equal(Promise.Status.Rejected)
			end)
		end)
	end)

	describe("Promise.allSettled", function()
		it("should resolve with an array of PromiseStatuses", function()
			local reject
			local p = Promise.allSettled({
				Promise.resolve(),
				Promise.reject(),
				Promise.resolve(),
				Promise.new(function(_, r)
					reject = r
				end),
			})

			expect(p:getStatus()).to.equal(Promise.Status.Started)
			reject()
			expect(p:getStatus()).to.equal(Promise.Status.Resolved)
			expect(p._values[1][1]).to.equal(Promise.Status.Resolved)
			expect(p._values[1][2]).to.equal(Promise.Status.Rejected)
			expect(p._values[1][3]).to.equal(Promise.Status.Resolved)
			expect(p._values[1][4]).to.equal(Promise.Status.Rejected)
		end)

		it("should cancel promises if it is cancelled", function()
			local p = Promise.new(function() end)
			p:andThen(function() end)

			local promises = {
				Promise.new(function() end),
				Promise.new(function() end),
				p,
			}

			Promise.allSettled(promises):cancel()

			expect(promises[1]:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(promises[2]:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(promises[3]:getStatus()).to.equal(Promise.Status.Started)
		end)

		it("should not report rejections it observed as unhandled", function()
			local reason = "observed by allSettled"
			local unhandledCount = 0
			local unregister = Promise.onUnhandledRejection(function(_, value)
				if value == reason then
					unhandledCount += 1
				end
			end)

			local rejectLater
			Promise.allSettled({
				Promise.reject(reason),
				Promise.new(function(_, reject)
					rejectLater = reject
				end),
			})
			rejectLater(reason)
			advanceTime()
			unregister()

			expect(unhandledCount).to.equal(0)
		end)

		it("should accept inputs whose finally doesn't return a Promise", function()
			local duckTyped = {
				andThen = function() end,
				finally = function(_, handler)
					handler(Promise.Status.Resolved)
				end,
			}

			local promise = Promise.allSettled({ duckTyped, Promise.resolve() })

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1][1]).to.equal(Promise.Status.Resolved)
		end)
	end)

	describe("Promise:await", function()
		it("should return the correct values", function()
			local promise = Promise.resolve(5, 6, nil, 7)

			local a, b, c, d, e = promise:await()

			expect(a).to.equal(true)
			expect(b).to.equal(5)
			expect(c).to.equal(6)
			expect(d).to.equal(nil)
			expect(e).to.equal(7)
		end)

		it("should work if yielding is needed", function()
			local ran = false
			task.spawn(function()
				local _, actualTime = Promise.delay(1):await()
				expect(type(actualTime)).to.equal("number")
				ran = true
			end)

			advanceTime(2)
			expect(ran).to.equal(true)
		end)
	end)

	describe("Promise:expect", function()
		it("should throw the correct values", function()
			local rejectionValue = {}
			local promise = Promise.reject(rejectionValue)

			local success, value = pcall(function()
				promise:expect()
			end)

			expect(success).to.equal(false)
			expect(value).to.equal(rejectionValue)
		end)
	end)

	describe("Promise:now", function()
		it("should resolve if the Promise is resolved", function()
			local success, value = Promise.resolve("foo"):now():_unwrap()

			expect(success).to.equal(true)
			expect(value).to.equal("foo")
		end)

		it("should reject if the Promise is not resolved", function()
			local success, value = Promise.new(function() end):now():_unwrap()

			expect(success).to.equal(false)
			expect(Promise.Error.isKind(value, "NotResolvedInTime")).to.equal(true)
		end)

		it("should reject with a custom rejection value", function()
			local success, value = Promise.new(function() end):now("foo"):_unwrap()

			expect(success).to.equal(false)
			expect(value).to.equal("foo")
		end)
	end)

	describe("Promise.each", function()
		it("should iterate", function()
			local ok, result = Promise.each({
				"foo",
				"bar",
				"baz",
				"qux",
			}, function(...)
				return { ... }
			end):_unwrap()

			expect(ok).to.equal(true)
			expect(result[1][1]).to.equal("foo")
			expect(result[1][2]).to.equal(1)
			expect(result[2][1]).to.equal("bar")
			expect(result[2][2]).to.equal(2)
			expect(result[3][1]).to.equal("baz")
			expect(result[3][2]).to.equal(3)
			expect(result[4][1]).to.equal("qux")
			expect(result[4][2]).to.equal(4)
		end)

		it("should iterate serially", function()
			local resolves = {}
			local callCounts = {}

			local promise = Promise.each({
				"foo",
				"bar",
				"baz",
			}, function(value, index)
				callCounts[index] = (callCounts[index] or 0) + 1

				return Promise.new(function(resolve)
					table.insert(resolves, function()
						resolve(value:upper())
					end)
				end)
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			expect(#resolves).to.equal(1)
			expect(callCounts[1]).to.equal(1)
			expect(callCounts[2]).to.never.be.ok()

			table.remove(resolves, 1)()

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			expect(#resolves).to.equal(1)
			expect(callCounts[1]).to.equal(1)
			expect(callCounts[2]).to.equal(1)
			expect(callCounts[3]).to.never.be.ok()

			table.remove(resolves, 1)()

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			expect(callCounts[1]).to.equal(1)
			expect(callCounts[2]).to.equal(1)
			expect(callCounts[3]).to.equal(1)

			table.remove(resolves, 1)()

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(type(promise._values[1])).to.equal("table")
			expect(type(promise._values[2])).to.equal("nil")

			local result = promise._values[1]

			expect(result[1]).to.equal("FOO")
			expect(result[2]).to.equal("BAR")
			expect(result[3]).to.equal("BAZ")
		end)

		it("should reject with the value if the predicate promise rejects", function()
			local promise = Promise.each({ 1, 2, 3 }, function()
				return Promise.reject("foobar")
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(promise._values[1]).to.equal("foobar")
		end)

		it("should allow Promises to be in the list and wait when it gets to them", function()
			local innerResolve
			local innerPromise = Promise.new(function(resolve)
				innerResolve = resolve
			end)

			local promise = Promise.each({
				innerPromise,
			}, function(value)
				return value * 2
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)

			innerResolve(2)

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1][1]).to.equal(4)
		end)

		it("should reject with the value if a Promise from the list rejects", function()
			local called = false
			local promise = Promise.each({ 1, 2, Promise.reject("foobar") }, function(value)
				called = true
				return "never"
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(promise._values[1]).to.equal("foobar")
			expect(called).to.equal(false)
		end)

		it("should reject immediately if there's a cancelled Promise in the list initially", function()
			local cancelled = Promise.new(function() end)
			cancelled:cancel()

			local called = false
			local promise = Promise.each({ 1, 2, cancelled }, function()
				called = true
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(called).to.equal(false)
			expect(promise._values[1].kind).to.equal(Promise.Error.Kind.AlreadyCancelled)
		end)

		it("should stop iteration if Promise.each is cancelled", function()
			local callCounts = {}

			local promise = Promise.each({
				"foo",
				"bar",
				"baz",
			}, function(value, index)
				callCounts[index] = (callCounts[index] or 0) + 1

				return Promise.new(function() end)
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)
			expect(callCounts[1]).to.equal(1)
			expect(callCounts[2]).to.never.be.ok()

			promise:cancel()

			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
			expect(callCounts[1]).to.equal(1)
			expect(callCounts[2]).to.never.be.ok()
		end)

		it("should cancel the Promise returned from the predicate if Promise.each is cancelled", function()
			local innerPromise

			local promise = Promise.each({
				"foo",
				"bar",
				"baz",
			}, function(value, index)
				innerPromise = Promise.new(function() end)
				return innerPromise
			end)

			promise:cancel()

			expect(innerPromise:getStatus()).to.equal(Promise.Status.Cancelled)
		end)

		it("should cancel Promises in the list if Promise.each is cancelled", function()
			local innerPromise = Promise.new(function() end)

			local promise = Promise.each({ innerPromise }, function() end)

			promise:cancel()

			expect(innerPromise:getStatus()).to.equal(Promise.Status.Cancelled)
		end)
	end)

	describe("Promise.retry", function()
		it("should retry N times", function()
			local counter = 0

			local promise = Promise.retry(function(parameter)
				expect(parameter).to.equal("foo")

				counter = counter + 1

				if counter == 5 then
					return Promise.resolve("ok")
				end

				return Promise.reject("fail")
			end, 5, "foo")

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal("ok")
		end)

		it("should reject if threshold is exceeded", function()
			local promise = Promise.retry(function()
				return Promise.reject("fail")
			end, 5)

			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
			expect(promise._values[1]).to.equal("fail")
		end)

		it("should call the callback at most `times` times, and at least once", function()
			for _, case in {
				{ times = 3, calls = 3 },
				{ times = 1.5, calls = 1 },
				{ times = 1, calls = 1 },
				{ times = 0, calls = 1 },
			} do
				local calls = 0
				local promise = Promise.retry(function()
					calls += 1
					return Promise.reject("fail")
				end, case.times)
				promise:catch(function() end)

				expect(calls).to.equal(case.calls)
			end
		end)

		it("should retry when the callback throws", function()
			local calls = 0
			local promise = Promise.retry(function()
				calls += 1
				if calls < 3 then
					error("fail")
				end
				return "ok"
			end, 3)

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal("ok")
		end)
	end)

	describe("Promise.retryWithDelay", function()
		it("should retry after a delay", function()
			local counter = 0

			local promise = Promise.retryWithDelay(function(parameter)
				expect(parameter).to.equal("foo")

				counter = counter + 1

				if counter == 3 then
					return Promise.resolve("ok")
				end

				return Promise.reject("fail")
			end, 3, 10, "foo")

			expect(counter).to.equal(1)

			advanceTime(11)

			expect(counter).to.equal(2)

			advanceTime(11)

			expect(counter).to.equal(3)

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal("ok")
		end)

		it("should call the callback at most `times` times, and retry when it throws", function()
			local calls = 0
			local promise = Promise.retryWithDelay(function()
				calls += 1
				error("fail")
			end, 2, 1)
			promise:catch(function() end)

			advanceTime(3)

			expect(calls).to.equal(2)
			expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
		end)
	end)

	describe("Promise.fromEvent", function()
		it("should convert a Promise into an event", function()
			local event = Instance.new("BindableEvent")

			local promise = Promise.fromEvent(event.Event)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)

			event:Fire("foo")

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal("foo")
		end)

		it("should convert a Promise into an event with the predicate", function()
			local event = Instance.new("BindableEvent")

			local promise = Promise.fromEvent(event.Event, function(param)
				return param == "foo"
			end)

			expect(promise:getStatus()).to.equal(Promise.Status.Started)

			event:Fire("bar")

			expect(promise:getStatus()).to.equal(Promise.Status.Started)

			event:Fire("foo")

			expect(promise:getStatus()).to.equal(Promise.Status.Resolved)
			expect(promise._values[1]).to.equal("foo")
		end)

		it("should reject and disconnect if the predicate errors or returns a non-boolean", function()
			for _, predicate in {
				function()
					error("predicate failed")
				end,
				function()
					return "yes"
				end,
			} do
				local listener
				local disconnected = false
				local event = {
					Connect = function(_, callback)
						listener = callback
						return {
							Disconnect = function()
								disconnected = true
							end,
						}
					end,
				}

				local promise = Promise.fromEvent(event, predicate)
				promise:catch(function() end)

				expect(function()
					listener("foo")
				end).never.to.throw()
				expect(promise:getStatus()).to.equal(Promise.Status.Rejected)
				expect(disconnected).to.equal(true)
			end
		end)

		it("should ignore fires after it settles, even ones the event delivers late", function()
			local listener
			local event = {
				Connect = function(_, callback)
					listener = callback
					-- Fires before Connect returns, like a RemoteEvent with queued events.
					callback("first")
					callback("second")
					return { Disconnect = function() end }
				end,
			}

			local predicateCalls = 0
			local promise = Promise.fromEvent(event, function()
				predicateCalls += 1
				return true
			end)
			listener("third")

			expect(promise._values[1]).to.equal("first")
			expect(predicateCalls).to.equal(1)
		end)

		it("should not error when cancelled after resolving with a pending Promise", function()
			local listener
			local event = {
				Connect = function(_, callback)
					listener = callback
					return { Disconnect = function() end }
				end,
			}

			local promise = Promise.fromEvent(event)
			listener(Promise.new(function() end))

			expect(function()
				promise:cancel()
			end).never.to.throw()
			expect(promise:getStatus()).to.equal(Promise.Status.Cancelled)
		end)
	end)

	describe("Promise.is", function()
		it("should work with current version", function()
			local promise = Promise.resolve(1)

			expect(Promise.is(promise)).to.equal(true)
		end)

		it("should work with any object with an andThen", function()
			local obj = {
				andThen = function()
					return 1
				end,
			}

			expect(Promise.is(obj)).to.equal(true)
		end)

		it("should work with older promises", function()
			local OldPromise = {}
			OldPromise.prototype = {}
			OldPromise.__index = OldPromise.prototype

			function OldPromise.prototype:andThen() end

			local oldPromise = setmetatable({}, OldPromise)

			expect(Promise.is(oldPromise)).to.equal(true)
		end)
	end)
end
