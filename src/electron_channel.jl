# ── Starting Electron and pairing requests with replies ─────────────
#
# ElectronCall pairs a reply with its request by position on an application's
# single connection (write one line, read the next line) and carries no
# request id. A request abandoned after its line was written (Ctrl-C while
# plotly.js draws a large export, an interrupted `redraw!`) leaves its reply in
# the pipe, and every later request then read the reply of the one before it:
# an export wrote the previous figure, `to_image` returned "ok". Renderer
# scripts are asynchronous and can finish out of order, so skipping "one line"
# after an interrupt would not be enough either.
#
# PlotlySupply's own scripts therefore go through `_ec_run`: the script's value
# (or error) comes back tagged with a request id, the request line is written
# in one write with Ctrl-C deferred (the connection never holds half a
# request), and the
# reply loop skips replies that are not its own. ElectronCall's main.js answers
# every line it reads with exactly one line, so the number of replies that
# abandoned requests still owe is counted per application; an untagged line
# read while none is owed is the request's own reply (a script that failed
# before its tagging wrapper ran). ElectronCall's own commands (`Window`,
# `load`, `close`), which read one line themselves, run through `_ec_native`
# once the owed replies have arrived, with Ctrl-C deferred. A connection that
# cannot be resynchronised (owed replies that never arrive) is given up: its
# application is shut down (`_ec_poison!`) and a new one is started on demand.

# Live windows and the export renderer share one application. Keeping it
# separate from ElectronCall's global default establishes ownership even
# when other packages are using ElectronCall concurrently.
const _DEFAULT_ELECTRON_APP_LOCK = ReentrantLock()
const _DEFAULT_ELECTRON_APP = Ref{Any}(nothing)

# Bound (seconds) on starting Electron for a live window: generous, because a
# first launch (macOS checks a new binary) or a loaded machine takes many
# seconds; an export uses its own `timeout` instead.
const _ELECTRON_START_TIMEOUT_S = 120.0

"""
	_default_electron_app(ec; timeout_s = _ELECTRON_START_TIMEOUT_S, who = "PlotlySupply")

PlotlySupply's shared Electron application, started once even under concurrent
first use. A start that does not finish within `timeout_s` seconds (Electron cannot start: no
display, a broken install) is an error naming `who`, not a hang. An
application whose connection was given up (`_ec_poisoned`) is not returned.
"""
function _default_electron_app(
	ec;
	timeout_s::Real = _ELECTRON_START_TIMEOUT_S,
	who::AbstractString = "PlotlySupply",
)
	lock(_DEFAULT_ELECTRON_APP_LOCK) do
		app = _DEFAULT_ELECTRON_APP[]
		_export_app_is_alive(app) && !_ec_poisoned(app) && return app
		# ElectronCall does not return the process handle until after its
		# handshake. A unique launch argument lets startup cleanup identify
		# exactly that process if the handshake fails or is interrupted.
		launch_argument = "--plotlysupply-launch=" * _next_syncplot_id()
		# Chromium's disk and GPU caches are single-process resources. Windows
		# and exports share this profile while their application is alive.
		profile = mktempdir(; prefix = "plotlysupply-electron-")
		args = [launch_argument, "--user-data-dir=" * profile]
		start = () -> Base.invokelatest() do
			if _is_sandboxed_env()
				return ec.Application(; security = ec.development_config(), additional_electron_args = args)
			end
			return ec.Application(; additional_electron_args = args)
		end
		app = try
			_bounded_electron_start(start, timeout_s, who; launch_argument)
		catch
			_remove_electron_profile(profile)
			rethrow()
		end
		_record_owned_electron_app!(app, profile)
		_ec_is_real(ec) && _ec_run(ec, app, _CRASHED_PAGE_JS)
		_DEFAULT_ELECTRON_APP[] = app
		return app
	end
end

# Electron never answers a script whose page has crashed (its process ran out of
# memory, or was killed), and `_ec_run` waited for that answer with the connection
# locked: every window and export of the session hung. Run in Electron's main process,
# this makes the requests of a crashed page fail and closes its window, so that the
# next export opens a new one. A script may also limit its own time
# (`_ec_run_limited`): a page that is busy drawing runs no timer of its own, so its
# process is ended from here.
const _CRASHED_PAGE_JS = raw"""(function () {
  const electron = require('electron');
  electron.app.on('web-contents-created', function (event, contents) {
    const waiting = new Set();
    let crash = null;
    contents.on('render-process-gone', function (event, details) {
      if (details.reason === 'clean-exit') return;
      crash = crash || new Error('The page of this window crashed (' + details.reason + '). The window is closed.');
      waiting.forEach(function (fail) { fail(crash); });
      waiting.clear();
      setImmediate(function () {
        const window = electron.BrowserWindow.fromWebContents(contents);
        if (window && !window.isDestroyed()) window.destroy();
      });
    });
    for (const name of ['executeJavaScript', 'printToPDF']) {
      const run = contents[name].bind(contents);
      contents[name] = function (...args) {
        if (crash) return Promise.reject(crash);
        const limit = /plotlysupply-limit:([0-9]+)/.exec(String(args[0]).slice(0, 200));
        return new Promise(function (resolve, reject) {
          waiting.add(reject);
          const timer = limit && setTimeout(function () {
            crash = new Error('plotlysupply-limit');
            reject(crash);
            contents.forcefullyCrashRenderer();
          }, Number(limit[1]));
          run(...args).then(resolve, reject).finally(function () {
            clearTimeout(timer);
            waiting.delete(reject);
          });
        });
      };
    }
  });
  return 'ok';
})()"""

# ── Child processes of this Julia process ───────────────────────────
# libuv's handles of the running child processes (`uv_walk` over Julia's event
# loop, UV_PROCESS handles): each is the `Base.Process` object Julia created
# when it spawned that child, so a process found here is one this Julia
# started (no PID, executable or parent matching). Used to stop the Electron
# process of a start that timed out: ElectronCall spawns it inside
# `Application()` and, when the start is interrupted, rethrows without
# stopping it (platform-deps-01: hung Electron processes outlived Julia).
const _UV_WALK_HANDLES = Ptr{Cvoid}[]

function _uv_walk_collect(handle::Ptr{Cvoid}, ::Ptr{Cvoid})
	ccall(:uv_handle_get_type, Cint, (Ptr{Cvoid},), handle) == Base.UV_PROCESS &&
		push!(_UV_WALK_HANDLES, handle)
	return nothing
end

"""
	_live_child_processes() -> Vector{Base.Process}

The child processes this Julia process spawned whose libuv handle is still
open (running, or exited but not yet reaped). An empty vector, with a debug
log, if the event loop cannot be walked.
"""
function _live_child_processes()
	found = Base.Process[]
	try
		callback = @cfunction(_uv_walk_collect, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}))
		Base.iolock_begin()
		try
			empty!(_UV_WALK_HANDLES)
			ccall(:uv_walk, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}), Base.eventloop(), callback, C_NULL)
			for handle in _UV_WALK_HANDLES
				data = ccall(:jl_uv_handle_data, Ptr{Cvoid}, (Ptr{Cvoid},), handle)
				data == C_NULL && continue
				object = unsafe_pointer_to_objref(data)
				object isa Base.Process && push!(found, object)
			end
			empty!(_UV_WALK_HANDLES)
		finally
			Base.iolock_end()
		end
	catch err
		@debug "PlotlySupply: the child processes could not be listed." exception = err
		empty!(found)
	end
	return found
end

# Stop only the launch with the exact argument generated for that startup.
function _stop_abandoned_electron_start!(launch_argument::String)
	for proc in _live_child_processes()
		process_exited(proc) && continue
		proc.cmd isa Cmd && launch_argument in proc.cmd.exec || continue
		kill(proc, Base.SIGTERM)
		if !_wait_process_exit(proc, _ELECTRON_APP_TERM_TIMEOUT_S)
			kill(proc, Base.SIGKILL)
			_wait_process_exit(proc, _ELECTRON_APP_KILL_TIMEOUT_S) ||
				@warn "PlotlySupply: an Electron process that did not start in time could not be stopped." pid = getpid(proc)
		end
		return nothing
	end
	return nothing
end

# Run `start()`, which starts an Electron application, with a
# bound: ElectronCall's `Application()` waits in `accept` for the new Electron
# process to connect, forever if the process exited at once (no display) or
# hangs. When startup fails or is abandoned, interrupt the launch task
# (ElectronCall then closes its pipe servers) and stop the owned child.
function _bounded_electron_start(
	start,
	timeout_s::Real,
	who::AbstractString;
	launch_argument::String,
)
	timeout = Float64(timeout_s)
	(isfinite(timeout) && timeout > 0) || throw(ArgumentError(
		"$(who): the Electron start timeout must be a positive finite number of " *
		"seconds; got $(timeout_s).",
	))
	task = @async start()
	try
		timedwait(() -> istaskdone(task), timeout; pollint = 0.05) === :ok || error(
			"$(who): the Electron renderer did not start within $(timeout) s. Electron " *
			"needs a display (on a headless Linux machine run Julia under `xvfb-run`) " *
			"and a working Electron_jll installation.",
		)
		return fetch(task)
	catch err
		if !istaskdone(task)
			schedule(task, InterruptException(); error = true)
			timedwait(() -> istaskdone(task), 5.0; pollint = 0.05)
		end
		_stop_abandoned_electron_start!(launch_argument)
		err isa TaskFailedException && err.task === task && throw(task.exception)
		rethrow()
	end
end

mutable struct _ECChannelState
	owed::Int        # replies abandoned requests still owe
	poisoned::Bool   # the connection was given up
	# The request line being written. libuv writes it from this buffer; a
	# write interrupted while its task waited for libuv keeps it referenced
	# here (so the bytes stay valid) until the next request replaces it.
	inflight::Union{Nothing, String}
end

_ECChannelState(owed::Int, poisoned::Bool) = _ECChannelState(owed, poisoned, nothing)

const _EC_CHANNELS = WeakKeyDict{Any, _ECChannelState}()
const _EC_CHANNELS_LOCK = ReentrantLock()
const _EC_REQUEST_COUNTER = Threads.Atomic{UInt64}(0)
const _EC_REPLY_TAG = "__plotlysupply_reply"
# Bound (seconds) on waiting for the replies abandoned requests still owe
# before an ElectronCall command may use the connection. An abandoned export
# script settles within its own `timeout` (300 s by default), a live-window
# script within seconds.
const _EC_SETTLE_TIMEOUT_S = Ref(330.0)

# Whether `ec` is the real ElectronCall module; test doubles keep their own `run`.
_ec_is_real(ec) = ec isa Module && nameof(ec) === :ElectronCall

# The application of an ElectronCall window (`nothing` for other objects).
_ec_window_app(window) = hasproperty(window, :app) ? getproperty(window, :app) : nothing

function _ec_state(app)
	return lock(_EC_CHANNELS_LOCK) do
		get!(() -> _ECChannelState(0, false), _EC_CHANNELS, app)
	end
end

# The number of replies abandoned requests on `app` still owe.
function _ec_owed(app)
	app === nothing && return 0
	return lock(_EC_CHANNELS_LOCK) do
		state = get(_EC_CHANNELS, app, nothing)
		state === nothing ? 0 : state.owed
	end
end

function _ec_poisoned(app)
	app === nothing && return false
	return lock(_EC_CHANNELS_LOCK) do
		state = get(_EC_CHANNELS, app, nothing)
		state !== nothing && state.poisoned
	end
end

# Give up the connection of `app`: its replies can no longer be matched to
# requests, so an application PlotlySupply started is shut down with every
# window on it (a new one is started on demand); one the caller passed in is
# only marked, and requests to it fail.
function _ec_poison!(app, reason::AbstractString)
	state = _ec_state(app)
	state.poisoned && return nothing
	state.poisoned = true
	owned = lock(_OWNED_ELECTRON_APPS_LOCK) do
		haskey(_OWNED_ELECTRON_APPS, app)
	end
	@warn "PlotlySupply: $(reason); the Electron connection can no longer pair " *
		"requests with replies, so " * (owned ?
		"its application and windows are closed. Display the figures again to reopen them." :
		"requests to it now fail.")
	if owned
		# Requests on this connection cannot be answered reliably, so it is not
		# closed by request: closing the pipe makes Electron's main process
		# quit, and `_shutdown_electron_app!` (which skips `close` for an
		# application that no longer `exists`) waits for that, then signals it.
		hasproperty(app, :exists) && (app.exists = false)
		try
			close(app.connection)
		catch err
			err isa Base.IOError || @warn "PlotlySupply: closing an unusable Electron connection failed." exception = err
		end
		@async try
			_shutdown_electron_app!(app)
		catch err
			@warn "PlotlySupply: shutting down an unusable Electron application failed." exception = err
		end
	end
	return nothing
end

_ec_poisoned_error(who::AbstractString) = ErrorException(
	"$(who): the Electron connection was given up after an interrupted request (its " *
	"replies could no longer be matched to requests); open the figure in a new window.",
)

# `code` (one JavaScript expression, optionally followed by `;`) wrapped so its
# value or error comes back tagged with `id`. Renderer scripts may return
# promises; main-process scripts are evaluated synchronously by main.js.
function _ec_wrapped_script(code::AbstractString, id::String, window::Bool)
	expression = rstrip(c -> isspace(c) || c == ';', code)
	tag = _json_js(id)
	failure = "function (e) { return {$(_EC_REPLY_TAG): $(tag), error: {message: " *
		"String((e && e.message) || e), stack: (e && e.stack) || null}}; }"
	success = "function (v) { return {$(_EC_REPLY_TAG): $(tag), value: v === undefined ? null : v}; }"
	if window
		return "(function () { var p; try { p = Promise.resolve((\n$(expression)\n)); } " *
			"catch (e) { p = Promise.reject(e); } return p.then($(success), $(failure)); })()"
	end
	return "(function () { try { return ($(success))((\n$(expression)\n)); } " *
		"catch (e) { return ($(failure))(e); } })()"
end

# The tag of a parsed reply, or `nothing` for an untagged one.
function _ec_reply_tag(reply)
	reply isa AbstractDict || return nothing
	data = get(reply, "data", nothing)
	data isa AbstractDict || return nothing
	tag = get(data, _EC_REPLY_TAG, nothing)
	return tag isa AbstractString ? String(tag) : nothing
end

function _ec_js_error(ec, info, context::String)
	message = info isa AbstractDict ? string(get(info, "message", "Unknown JavaScript error")) : string(info)
	stack = info isa AbstractDict ? get(info, "stack", nothing) : nothing
	return Base.invokelatest(() -> ec.JSExecutionError(
		message;
		stack = stack isa AbstractString ? String(stack) : nothing,
		context = context,
	))
end

# The value of a reply as ElectronCall's `run` returns it, or its error.
function _ec_decode_reply(ec, reply, window::Bool)
	reply isa AbstractDict || error("PlotlySupply: unexpected reply from Electron: $(repr(reply))")
	context = window ? "renderer" : "main"
	data = get(reply, "data", nothing)
	if data isa AbstractDict && haskey(data, _EC_REPLY_TAG)
		haskey(data, "error") && throw(_ec_js_error(ec, data["error"], context))
		return get(data, "value", nothing)
	end
	# An untagged reply: what ElectronCall's `run` makes of it.
	if window
		status = get(reply, "status", nothing)
		status == "success" && return data
		status == "error" && throw(_ec_js_error(ec, get(reply, "error", nothing), context))
		error("PlotlySupply: invalid response format from Electron: $(repr(reply))")
	end
	haskey(reply, "error") && throw(_ec_js_error(ec, reply["error"], context))
	return data
end

# Read one framed reply line of `app`; the caller holds its `comm_lock`.
function _ec_read_reply(ec, app)
	line = try
		readline(app.connection)
	catch err
		err isa Base.IOError || rethrow()
		app.exists = false
		throw(Base.invokelatest(() -> ec.CommunicationError("Lost connection to Electron process", err)))
	end
	if isempty(line)
		app.exists = false
		throw(Base.invokelatest(() -> ec.CommunicationError("Empty response from Electron process")))
	end
	return line
end

"""
	_ec_run(ec, target, code::AbstractString) -> Any

Run the JavaScript expression `code` in `target` (an ElectronCall `Window`: in
its renderer; an `Application`: in Electron's main process) and return its
value; an error in the script raises `ElectronCall.JSExecutionError`. With the
real ElectronCall backend the reply is matched by a request id (see the top of
electron_channel.jl), so a request abandoned by an interrupt cannot hand its
reply to a later one. Other backends (test doubles) use their own `run`.
"""
function _ec_run(ec, target, code::AbstractString)
	_ec_is_real(ec) || return Base.invokelatest(() -> ec.run(target, code))
	window = Base.invokelatest(() -> target isa ec.Window)
	app = window ? target.app : target
	window && !target.exists &&
		throw(Base.invokelatest(() -> ec.WindowClosedError(target.id, "run")))
	app.exists || throw(Base.invokelatest(() -> ec.ApplicationError(
		"Cannot execute JavaScript in closed application",
	)))
	id = "ps" * string(Threads.atomic_add!(_EC_REQUEST_COUNTER, UInt64(1)) + 1)
	wrapped = String(_ec_wrapped_script(code, id, window))
	escaped = Base.invokelatest(() -> ec.escape_json_string(wrapped))
	command = window ?
		string("{\"cmd\":\"runcode\",\"target\":\"window\",\"winid\":", target.id,
			",\"code\":\"", escaped, "\"}") :
		string("{\"cmd\":\"runcode\",\"target\":\"app\",\"code\":\"", escaped, "\"}")
	state = _ec_state(app)
	return lock(app.comm_lock) do
		state.poisoned && throw(_ec_poisoned_error("PlotlySupply"))
		# The request and its newline go out as ONE write: libuv queues every
		# byte of it before the task waits, so an exception delivered into the
		# waiting task (an interrupt scheduled by a timeout, mres-02) cannot
		# leave half a line that Electron would join with the next request.
		# A real Ctrl-C is also deferred while the line is written and
		# delivered while the reply is awaited.
		line = string(command, '\n')
		state.inflight = line
		pending = true
		try
			disable_sigint() do
				try
					write(app.connection, line)
					flush(app.connection)
					state.inflight = nothing
				catch err
					err isa Base.IOError || rethrow()
					app.exists = false
					throw(Base.invokelatest(() -> ec.CommunicationError("Lost connection to Electron process", err)))
				end
			end
			while true
				response = _ec_read_reply(ec, app)
				# Receiving a line settles one request even when its JSON
				# is invalid. Only a successful decode can identify which.
				pending = false
				reply = Base.invokelatest(() -> ec.JSON.parse(response))
				tag = _ec_reply_tag(reply)
				if tag == id || (tag === nothing && state.owed == 0)
					return _ec_decode_reply(ec, reply, window)
				end
				# A reply an abandoned request owed.
				state.owed = max(state.owed - 1, 0)
				pending = true
			end
		finally
			# A request interrupted after its write was queued still owes a
			# reply, even if the write had not finished when the task stopped.
			pending && app.exists && (state.owed += 1)
		end
	end
end

# The reply of `code` (an expression whose value is a `Dict` with an `error` when it
# gives up by itself, `_guarded_export_script`) in the page of `win`. A page that has
# not answered `_EC_LIMIT_GRACE_S` after `timeout_s` runs a script that cannot be
# interrupted: it is ended (`_CRASHED_PAGE_JS`), which counts as a timeout.
const _EC_LIMIT_GRACE_S = 1.0
function _ec_run_limited(ec, win, code::AbstractString, timeout_s::Real)
	limit = round(Int64, 1000 * (timeout_s + _EC_LIMIT_GRACE_S))
	try
		return _ec_run(ec, win, "/*plotlysupply-limit:$(limit)*/" * code)
	catch err
		(hasproperty(err, :message) && occursin("plotlysupply-limit", string(err.message))) || rethrow()
		return Dict{String, Any}("timeout" => true,
			"error" => "drawing the figure did not finish within $(timeout_s) s")
	end
end

"""
	_ec_native(f, ec, app; who = "PlotlySupply")

Run `f()`, which issues one ElectronCall command on `app` that reads its own
reply (`Window`, `load`, `close`), once every reply that abandoned requests owe
has arrived, with Ctrl-C deferred so the command cannot be abandoned half-way.
If the owed replies do not arrive within `_EC_SETTLE_TIMEOUT_S[]` seconds the
connection is given up (`_ec_poison!`) and an error is raised. Other backends
run `f()` directly.
"""
function _ec_native(f, ec, app; who::AbstractString = "PlotlySupply")
	(_ec_is_real(ec) && app !== nothing && hasproperty(app, :comm_lock)) || return f()
	state = _ec_state(app)
	return lock(app.comm_lock) do
		state.poisoned && throw(_ec_poisoned_error(who))
		if state.owed > 0
			reader = @async while state.owed > 0
				_ec_read_reply(ec, app)
				state.owed -= 1
			end
			settled = try
				timedwait(() -> istaskdone(reader), _EC_SETTLE_TIMEOUT_S[]; pollint = 0.05) === :ok
			catch
				# Interrupted while waiting: the reader must not go on reading
				# once the lock is released.
				istaskdone(reader) || schedule(reader, InterruptException(); error = true)
				wait(reader; throw = false)
				rethrow()
			end
			if !settled
				istaskdone(reader) || schedule(reader, InterruptException(); error = true)
				_ec_poison!(app, "the replies of interrupted requests did not arrive")
				throw(_ec_poisoned_error(who))
			end
			try
				fetch(reader)
			catch
				_ec_poison!(app, "reading the replies of interrupted requests failed")
				throw(_ec_poisoned_error(who))
			end
		end
		return disable_sigint(f)
	end
end
