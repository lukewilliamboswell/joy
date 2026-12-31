## A pure TEA test session harness for running Joy apps under `roc test`, with
## no browser or Node needed.
##
## Start a session with [Test.start], drive it with [Test.send],
## [Test.respond_http], [Test.fail_http], [Test.advance_time],
## [Test.deliver_sub_exact] and [Test.tick_sub], and inspect state with [Test.model],
## [Test.logs], [Test.navigations], [Test.pending_http], [Test.pending_timers],
## [Test.port_sends] and [Test.focused]. Use [Test.replay] for a list of
## typed steps that also need to observe custom sends and subscriptions.
##
## [Effect.with_key] replaces the previous call with that key, even when
## one call is a timer and the other is HTTP. [Effect.cancel] removes the
## pending call, so advancing time or answering it cannot update the app.
import Console
import DOM
import Effect
import Http
import Navigation
import Port
import Sub
import Time
import Wire

NavigationEvent : { kind : [Navigate, PushUrl, ReplaceUrl], url : Str }

PortSend : { name : Str, value : Str }

PendingHttp(msg) : { request : Http.Request, effect : Effect(msg) }

PendingTimer(msg) : {
	id : U64,
	fire_at : U64,
	kind : [After, Debounce(Str)],
	effect : Effect(msg),
}

PendingInterval : {
	interval_ms : U32,
	next_at : U64,
}

TimerInfo : { fire_at : U64, kind : [After, Debounce(Str)] }

Test := [].{

	## An in-memory Joy app session holding the model, TEA callbacks, virtual
	## clock, pending HTTP requests and timers, and recorded side effects.
	Session(model, msg) := {
		model : model,
		trace : Trace,
		update : model, msg -> (model, List(Effect(msg))),
		subscriptions : model -> List(Sub(msg)),
		now_ms : U64,
		next_timer_id : U64,
		pending_http : List(PendingHttp(msg)),
		pending_timers : List(PendingTimer(msg)),
		intervals : List(PendingInterval),
		logs : List(Str),
		navigations : List(NavigationEvent),
		focus_requests : List(Str),
		port_sends : List(PortSend),
	}

	Program(model, msg) : {
		init : Str -> (model, List(Effect(msg))),
		update : model, msg -> (model, List(Effect(msg))),
		subscriptions : model -> List(Sub(msg)),
	}

	## Effects sent to the host and changes in the sources it listens to.
	## Two listeners with the same identity share one source.
	Observation : [Sent({ id : Str, args : List(U8) }), Started(Sub.Identity), Stopped(Sub.Identity)]

	Run(model, msg, context) : { session : Session(model, msg), context : context }
	ReplayError(issue) : [StartupFailed(issue), StepFailed({ index : U64, reason : issue }), SessionReplaced]

	## Run typed steps from any scenario compiler. The app's adapter interprets
	## each step with the ordinary session helpers and can query its real view.
	## `observe` receives sends and source changes at startup and after each
	## step, in order, before the next step runs. The harness discards these
	## observations after handing them over. Errors identify the failing step
	## (zero-based) without including its arguments or the model. Advance
	## the supplied session. Replacing it with [Test.start] would lose
	## observations, so doing so returns `Err(SessionReplaced)`.
	replay : {
		program : Program(model, msg),
		flags : Str,
		context : context,
		steps : List(step),
		observe : context, Observation -> Try(context, issue),
		advance : Run(model, msg, context), step -> Try(Run(model, msg, context), issue),
	} -> Try(Run(model, msg, context), ReplayError(issue))
	replay = |{ program, flags, context, steps, observe, advance }| {
		session = start_session(program, flags, Recording({ events: [], active: [] }))
		var $run = flush({ run: { context, session }, observe, at: Startup })?
		var $index = 0.U64
		for step in steps {
			index = $index
			next = advance($run, step) ? |reason| StepFailed({ index, reason })
			$run = flush({ run: next, observe, at: Step(index) })?
			$index = index + 1
		}
		Session.(finished) = $run.session
		Ok({ context: $run.context, session: Session.({ ..finished, trace: Quiet }) })
	}

	## Start a test session from an app's `init`, `update`, and
	## `subscriptions` functions and its initial flags string.
	start : Program(model, msg), Str -> Session(model, msg)
	start = |program, flags| start_session(program, flags, Quiet)

	## Send a message through `update`, recording any returned effects and
	## syncing active `Time.every` subscriptions.
	send : Session(model, msg), msg -> Session(model, msg)
	send = |session, msg| sync_subscriptions(apply_message(session, msg))

	## Complete the first pending HTTP request matching `matcher` (exact URI,
	## HTTP method, `"METHOD URI"`, or URI substring) with `response`, and feed
	## the resulting message through `update`.
	respond_http : Session(model, msg), Str, Http.Response -> Try(Session(model, msg), [NoMatchingRequest(Str)])
	respond_http = |Session.(state), matcher, response| {
		idx = find_http_match(state.pending_http, matcher) ? |_| NoMatchingRequest(matcher)
		entry = state.pending_http.get(idx) ? |_| NoMatchingRequest(matcher)
		remaining = remove_at(state.pending_http, idx)
		next_session = Session.({ ..state, pending_http: remaining })
		msg = Http.respond(entry.effect, response) ? |_| NoMatchingRequest(matcher)
		Ok(send(next_session, msg))
	}

	## Fail the first pending HTTP request matching `matcher` (exact URI, HTTP
	## method, `"METHOD URI"`, or URI substring) with `Timeout` or
	## `NetworkError`, and feed the resulting message through `update`.
	fail_http : Session(model, msg), Str, [Timeout, NetworkError] -> Try(Session(model, msg), [NoMatchingRequest(Str)])
	fail_http = |Session.(state), matcher, err| {
		idx = find_http_match(state.pending_http, matcher) ? |_| NoMatchingRequest(matcher)
		entry = state.pending_http.get(idx) ? |_| NoMatchingRequest(matcher)
		remaining = remove_at(state.pending_http, idx)
		next_session = Session.({ ..state, pending_http: remaining })
		msg = Http.fail(entry.effect, err) ? |_| NoMatchingRequest(matcher)
		Ok(send(next_session, msg))
	}

	## Advance the virtual clock by `ms` milliseconds, firing due `Time.after`
	## and `Time.debounce` effects and ticking matching `Time.every`
	## subscriptions in chronological order.
	advance_time : Session(model, msg), U64 -> Session(model, msg)
	advance_time = |Session.(state), ms| {
		target_ms = state.now_ms + ms
		advance_loop(Session.(state), target_ms)
	}

	## Broadcast to every source named `sub_id`, regardless of its arguments.
	## Use [Test.deliver_sub_exact] for a particular request.
	deliver_sub : Session(model, msg), Str, List(U8) -> Session(model, msg)
	deliver_sub = |Session.(state), sub_id, event_bytes| {
		matching = (state.subscriptions)(state.model).keep_if(|sub| sub.identity().id == sub_id)
		fire_subs(Session.(state), matching, event_bytes)
	}

	## Fire the source identified by [Sub.identity]. All callbacks sharing it
	## receive the event in declaration order, as they do in the browser.
	## A missing or retired source returns `Err(NoMatchingSubscription)`.
	deliver_sub_exact : Session(model, msg), Sub.Identity, List(U8) -> Try(Session(model, msg), [NoMatchingSubscription])
	deliver_sub_exact = |Session.(state), identity, event_bytes| {
		matching = (state.subscriptions)(state.model).keep_if(|sub| sub.identity() == identity)
		if matching.is_empty() {
			return Err(NoMatchingSubscription)
		}
		Ok(fire_subs(Session.(state), matching, event_bytes))
	}

	## Fire every `Time.every` subscription matching `interval_ms` at the
	## session's current virtual clock time, feeding each resulting message
	## through `update` in order.
	tick_sub : Session(model, msg), U32 -> Session(model, msg)
	tick_sub = |Session.(state), interval_ms| {
		now = state.now_ms.to_i64_wrap()
		matching = (state.subscriptions)(state.model).keep_if(|sub| Time.as_every(sub) == Ok(interval_ms))
		updated = matching.fold(
			Session.(state),
			|s, sub|
				match Time.tick(sub, now) {
					Ok(msg) => apply_message(s, msg)
					Err(_) => s
				},
		)
		sync_subscriptions(updated)
	}

	## The app's current model.
	model : Session(model, msg) -> model
	model = |Session.(state)| state.model

	## All `Console.log` messages recorded so far, in order.
	logs : Session(model, msg) -> List(Str)
	logs = |Session.(state)| state.logs

	## All `Navigation` effects recorded so far, in order.
	navigations : Session(model, msg) -> List(NavigationEvent)
	navigations = |Session.(state)| state.navigations

	## Pending HTTP requests waiting for a response or failure.
	pending_http : Session(model, msg) -> List(Http.Request)
	pending_http = |Session.(state)| state.pending_http.map(|entry| entry.request)

	## Pending `Time.after` and `Time.debounce` timers, in chronological
	## order.
	pending_timers : Session(model, msg) -> List(TimerInfo)
	pending_timers = |Session.(state)|
		state.pending_timers.map(|timer| { fire_at: timer.fire_at, kind: timer.kind })

	## All `Port.send` effects recorded so far, in order.
	port_sends : Session(model, msg) -> List(PortSend)
	port_sends = |Session.(state)| state.port_sends

	## All `DOM.focus` selectors requested so far, in order.
	focused : Session(model, msg) -> List(Str)
	focused = |Session.(state)| state.focus_requests

	## The session's current virtual clock time, in milliseconds.
	now_ms : Session(model, msg) -> U64
	now_ms = |Session.(state)| state.now_ms
}

Trace : [Quiet, Recording({ events : List(Test.Observation), active : List(Sub.Identity) })]

flush : {
	run : Test.Run(model, msg, context),
	observe : context, Test.Observation -> Try(context, issue),
	at : [Startup, Step(U64)],
} -> Try(Test.Run(model, msg, context), Test.ReplayError(issue))
flush = |{ run: { context, session: Session.(state) }, observe, at }| match state.trace {
	Quiet => Err(SessionReplaced)
	Recording(trace) => {
		next = trace.events.fold_try(context, observe) ? |reason| match at {
			Startup => StartupFailed(reason)
			Step(index) => StepFailed({ index, reason })
		}
		Ok({ context: next, session: Session.({ ..state, trace: Recording({ ..trace, events: [] }) }) })
	}
}

## Start new sources in declaration order, then retire the old ones.
## A changed or duplicated callback leaves its source alive.
record_sources : Trace, List(Sub(msg)) -> Trace
record_sources = |trace, subscriptions| match trace {
	Quiet => Quiet
	Recording(previous) => {
		prior = Set.from_list(previous.active)
		var $seen = Set.empty()
		var $active = []
		var $events = previous.events
		for sub in subscriptions {
			identity = sub.identity()
			if !$seen.contains(identity) {
				$seen = $seen.insert(identity)
				$active = $active.append(identity)
				if !prior.contains(identity) {
					$events = $events.append(Started(identity))
				}
			}
		}
		for identity in previous.active {
			if !$seen.contains(identity) {
				$events = $events.append(Stopped(identity))
			}
		}
		Recording({ active: $active, events: $events })
	}
}

start_session : Test.Program(model, msg), Str, Trace -> Test.Session(model, msg)
start_session = |program, flags, trace| {
	(initial_model, effects) = (program.init)(flags)
	base = Session.(
		{
			model: initial_model,
			trace,
			update: program.update,
			subscriptions: program.subscriptions,
			now_ms: 0,
			next_timer_id: 0,
			pending_http: [],
			pending_timers: [],
			intervals: [],
			logs: [],
			navigations: [],
			focus_requests: [],
			port_sends: [],
		},
	)
	sync_subscriptions(record_effects(base, effects))
}

apply_message : Test.Session(model, msg), msg -> Test.Session(model, msg)
apply_message = |Session.(state), msg| {
	(next_model, effects) = (state.update)(state.model, msg)
	record_effects(Session.({ ..state, model: next_model }), effects)
}

## One source can have several callbacks. The browser takes them from
## the old view and synchronizes subscriptions once after the batch.
fire_subs : Test.Session(model, msg), List(Sub(msg)), List(U8) -> Test.Session(model, msg)
fire_subs = |session, matching, event_bytes|
	sync_subscriptions(matching.fold(session, |s, sub| apply_message(s, sub.deliver(event_bytes))))

# --- Effect recording ---

record_effects : Test.Session(model, msg), List(Effect(msg)) -> Test.Session(model, msg)
record_effects = |session, effects|
	effects.fold(session, record_effect)

record_effect : Test.Session(model, msg), Effect(msg) -> Test.Session(model, msg)
record_effect = |Session.(state), effect| {
	traced = match state.trace {
		Quiet => Session.(state)
		Recording(trace) => match effect.describe() {
			Send(sent) => Session.({ ..state, trace: Recording({ ..trace, events: trace.events.append(Sent(sent)) }) })
			_ => Session.(state)
		}
	}
	active = match effect.key() {
		Ok(key) => cancel_key(traced, key)
		Err(Unkeyed) => traced
	}
	record_active(active, effect)
}

## The runtime owns one active call per key across all effect kinds.
cancel_key : Test.Session(model, msg), Str -> Test.Session(model, msg)
cancel_key = |Session.(state), key|
	Session.(
		{
			..state,
			pending_http: state.pending_http.drop_if(|entry| entry.effect.key() == Ok(key)),
			pending_timers: state.pending_timers.drop_if(|timer| timer.effect.key() == Ok(key)),
		},
	)

record_active : Test.Session(model, msg), Effect(msg) -> Test.Session(model, msg)
record_active = |Session.(state), effect|
	match effect.describe() {
		Cancel(key) => cancel_key(Session.(state), key)

		Log(message) =>
			Session.({ ..state, logs: state.logs.append(message) })

		Call({ id: "joy/http/send", .. }) =>
			match Http.as_request(effect) {
				Ok(request) =>
					Session.({ ..state, pending_http: state.pending_http.append({ request, effect }) })
				Err(_) => Session.(state)
			}

		Call({ id: "joy/time/after", .. }) =>
			match Time.as_after(effect) {
				Ok(delay_ms) => {
					timer = {
						id: state.next_timer_id,
						fire_at: state.now_ms + delay_ms,
						kind: After,
						effect,
					}
					Session.(
						{
							..state,
							next_timer_id: state.next_timer_id + 1,
							pending_timers: insert_timer(state.pending_timers, timer),
						},
					)
				}
				Err(_) => Session.(state)
			}

		Call({ id: "joy/time/debounce", args }) =>
			match read_debounce(args) {
				Ok({ key, delay_ms }) => {
					without_old = state.pending_timers.drop_if(|t| t.kind == Debounce(key))
					timer = {
						id: state.next_timer_id,
						fire_at: state.now_ms + delay_ms,
						kind: Debounce(key),
						effect,
					}
					Session.(
						{
							..state,
							next_timer_id: state.next_timer_id + 1,
							pending_timers: insert_timer(without_old, timer),
						},
					)
				}
				Err(_) => Session.(state)
			}

		Send({ id: "joy/time/cancel", args }) =>
			match read_str(args) {
				Ok(key) =>
					Session.({ ..state, pending_timers: state.pending_timers.drop_if(|t| t.kind == Debounce(key)) })
				Err(_) => Session.(state)
			}

		Send({ id: "joy/navigation/navigate", args }) =>
			match read_str(args) {
				Ok(url) =>
					Session.({ ..state, navigations: state.navigations.append({ kind: Navigate, url }) })
				Err(_) => Session.(state)
			}

		Send({ id: "joy/navigation/push_url", args }) =>
			match read_str(args) {
				Ok(url) =>
					Session.({ ..state, navigations: state.navigations.append({ kind: PushUrl, url }) })
				Err(_) => Session.(state)
			}

		Send({ id: "joy/navigation/replace_url", args }) =>
			match read_str(args) {
				Ok(url) =>
					Session.({ ..state, navigations: state.navigations.append({ kind: ReplaceUrl, url }) })
				Err(_) => Session.(state)
			}

		Send({ id: "joy/dom/focus", args }) =>
			match read_str(args) {
				Ok(selector) =>
					Session.({ ..state, focus_requests: state.focus_requests.append(selector) })
				Err(_) => Session.(state)
			}

		Send({ id: "joy/port/send", args }) =>
			match read_port_send(args) {
				Ok(entry) =>
					Session.({ ..state, port_sends: state.port_sends.append(entry) })
				Err(_) => Session.(state)
			}

		_ => Session.(state)
	}

read_str : List(U8) -> Try(Str, Wire.Problem)
read_str = |args|
	Wire.reader(args).str().map_ok(|(s, _)| s)

read_debounce : List(U8) -> Try({ key : Str, delay_ms : U64 }, Wire.Problem)
read_debounce = |args| {
	r = Wire.reader(args)
	(key, r1) = r.str()?
	(delay_u32, _) = r1.u32()?
	Ok({ key, delay_ms: delay_u32.to_u64() })
}

read_port_send : List(U8) -> Try(PortSend, Wire.Problem)
read_port_send = |args| {
	r = Wire.reader(args)
	(name, r1) = r.str()?
	(value, _) = r1.str()?
	Ok({ name, value })
}

# --- HTTP request matching ---

find_http_match : List(PendingHttp(msg)), Str -> Try(U64, [NotFound])
find_http_match = |pending, matcher|
	match pending.find_first_index(|entry| entry.request.uri == matcher) {
		Ok(idx) => Ok(idx)
		Err(_) =>
			match pending.find_first_index(|entry| Http.method_to_str(entry.request.method) == matcher) {
				Ok(idx) => Ok(idx)
				Err(_) =>
					match pending.find_first_index(|entry| "${Http.method_to_str(entry.request.method)} ${entry.request.uri}" == matcher) {
						Ok(idx) => Ok(idx)
						Err(_) =>
							pending.find_first_index(|entry| entry.request.uri.contains(matcher))
					}
			}
	}

remove_at : List(a), U64 -> List(a)
remove_at = |list, idx|
	list.take_first(idx).concat(list.drop_first(idx + 1))

# --- Timer & interval scheduling ---

insert_timer : List(PendingTimer(msg)), PendingTimer(msg) -> List(PendingTimer(msg))
insert_timer = |timers, timer| {
	split_at = timers.find_first_index(|t| t.fire_at > timer.fire_at or (t.fire_at == timer.fire_at and t.id > timer.id))
	match split_at {
		Ok(idx) => timers.take_first(idx).append(timer).concat(timers.drop_first(idx))
		Err(_) => timers.append(timer)
	}
}

sync_subscriptions : Test.Session(model, msg) -> Test.Session(model, msg)
sync_subscriptions = |Session.(state)| {
	subscriptions = (state.subscriptions)(state.model)
	trace = record_sources(state.trace, subscriptions)
	active_ms =
		subscriptions
			.keep_oks(Time.as_every)
			.drop_if(|ms| ms == 0)
			.fold([], |acc, ms| if (acc.contains(ms)) acc else acc.append(ms))

	kept = state.intervals.keep_if(|iv| active_ms.contains(iv.interval_ms))
	next_intervals =
		active_ms.fold(
			kept,
			|acc, ms|
				if acc.any(|iv| iv.interval_ms == ms) {
					acc
				} else {
					acc.append({ interval_ms: ms, next_at: state.now_ms + ms.to_u64() })
				},
		)
	Session.({ ..state, trace, intervals: next_intervals })
}

next_interval_idx : List(PendingInterval), U64 -> Try((U64, PendingInterval), [None])
next_interval_idx = |intervals, target_ms|
	intervals.fold(
		(0, Err(None)),
		|(i, best), iv| {
			candidate =
				if iv.next_at <= target_ms {
					match best {
						Err(_) => Ok((i, iv))
						Ok((_, prev)) => if (iv.next_at < prev.next_at) Ok((i, iv)) else best
					}
				} else {
					best
				}
			(i + 1, candidate)
		},
	).1

advance_loop : Test.Session(model, msg), U64 -> Test.Session(model, msg)
advance_loop = |Session.(state), target_ms| {
	due_timer =
		match state.pending_timers {
			[first, ..] if first.fire_at <= target_ms => Ok(first)
			_ => Err(None)
		}
	due_interval = next_interval_idx(state.intervals, target_ms)

	match (due_timer, due_interval) {
		(Err(_), Err(_)) =>
			Session.({ ..state, now_ms: target_ms })

		(Ok(timer), Err(_)) =>
			advance_loop(fire_timer(Session.(state), timer), target_ms)

		(Ok(timer), Ok((_, iv))) if timer.fire_at <= iv.next_at =>
			advance_loop(fire_timer(Session.(state), timer), target_ms)

		(_, Ok((idx, iv))) =>
			advance_loop(fire_interval(Session.(state), idx, iv), target_ms)
	}
}

fire_timer : Test.Session(model, msg), PendingTimer(msg) -> Test.Session(model, msg)
fire_timer = |Session.(state), timer| {
	remaining = state.pending_timers.drop_if(|t| t.id == timer.id)
	advanced = Session.({ ..state, now_ms: timer.fire_at, pending_timers: remaining })
	match Time.fire(timer.effect, timer.fire_at.to_i64_wrap()) {
		Ok(msg) => Test.send(advanced, msg)
		Err(_) => advanced
	}
}

fire_interval : Test.Session(model, msg), U64, PendingInterval -> Test.Session(model, msg)
fire_interval = |Session.(state), idx, iv| {
	at = iv.next_at
	updated_iv = { interval_ms: iv.interval_ms, next_at: at + iv.interval_ms.to_u64() }
	updated_intervals = state.intervals.take_first(idx).append(updated_iv).concat(state.intervals.drop_first(idx + 1))
	advanced = Session.({ ..state, now_ms: at, intervals: updated_intervals })
	Test.tick_sub(advanced, iv.interval_ms)
}

# --- Tests ---

test_app = {
	init: |flags|
		(
			{
				count: 0,
				status: flags,
				paused: False,
				last_tick: 0,
				search: "",
				url: "/",
				port_msg: "",
				ticks: 0,
			},
			[Console.log("started:${flags}")],
		),
	update: |model, msg|
		match msg {
			Inc => ({ ..model, count: model.count + 1 }, [Console.log("inc")])
			Fetch => (model, [Http.get("/api/todos?page=1", |res| GotHttp(res))])
			GotHttp(Ok(resp)) => ({ ..model, status: Str.from_utf8_lossy(resp.body) }, [])
			GotHttp(Err(HttpErr(Timeout))) => ({ ..model, status: "timeout" }, [])
			GotHttp(Err(HttpErr(NetworkError))) => ({ ..model, status: "network" }, [])
			StartDelay(ms) => (model, [Time.after(ms, |now| Delayed(now))])
			Delayed(now) => ({ ..model, last_tick: now, count: model.count + 1 }, [])
			TypeSearch(q) => ({ ..model, search: q }, [Time.debounce("search", 300, |now| SearchFired(now))])
			SearchFired(now) => ({ ..model, status: "searched:${model.search}@${now.to_str()}" }, [])
			CancelSearch => (model, [Time.cancel("search")])
			Pause => ({ ..model, paused: True }, [])
			Resume => ({ ..model, paused: False }, [])
			Tick(now) => ({ ..model, last_tick: now, ticks: model.ticks + 1 }, [])
			Go(url) => (model, [Navigation.push_url(url)])
			Replace(url) => (model, [Navigation.replace_url(url)])
			HardNav(url) => (model, [Navigation.navigate(url)])
			Focus(sel) => (model, [DOM.focus(sel)])
			EmitPort(name, val) => (model, [Port.send(name, val)])
			PortArrived(val) => ({ ..model, port_msg: val }, [])
			UrlChanged(url) => ({ ..model, url }, [])
		},
	subscriptions: |model| {
		base = [
			Navigation.on_url_change(|url| UrlChanged(url)),
			Port.listen("in", |val| PortArrived(val)),
		]
		if model.paused {
			base
		} else {
			base.append(Time.every(1000, |now| Tick(now)))
		}
	},
}

# start, send, logs, navigations, focused, port_sends
expect {
	s0 = Test.start(test_app, "boot")
	s1 = Test.send(s0, Inc)
	s2 = Test.send(s1, Go("/home"))
	s3 = Test.send(s2, Replace("?q=1"))
	s4 = Test.send(s3, HardNav("/login"))
	s5 = Test.send(s4, Focus("#title"))
	s6 = Test.send(s5, EmitPort("out", "42"))
	Test.model(s6).count == 1
		and Test.model(s6).status == "boot"
		and Test.logs(s6) == ["started:boot", "inc"]
		and Test.navigations(s6)
			== [
				{ kind: PushUrl, url: "/home" },
				{ kind: ReplaceUrl, url: "?q=1" },
				{ kind: Navigate, url: "/login" },
			]
		and Test.focused(s6) == ["#title"]
		and Test.port_sends(s6) == [{ name: "out", value: "42" }]
}

# respond_http matches exact URL, method, "METHOD URL", and substring, and removes matched request
expect {
	s0 = Test.send(Test.start(test_app, "idle"), Fetch)
	pending_ok = Test.pending_http(s0).len() == 1
	r_sub = Test.respond_http(s0, "/todos", { status: 200, headers: [], body: "ok-sub".to_utf8() })
	r_method = Test.respond_http(s0, "GET", { status: 200, headers: [], body: "ok-method".to_utf8() })
	r_exact = Test.respond_http(s0, "/api/todos?page=1", { status: 200, headers: [], body: "ok-exact".to_utf8() })
	r_full = Test.respond_http(s0, "GET /api/todos?page=1", { status: 200, headers: [], body: "ok-full".to_utf8() })
	r_miss = Test.respond_http(s0, "/missing", { status: 404, headers: [], body: [] })
	after_exact =
		match r_exact {
			Ok(s1) =>
				Test.model(s1).status == "ok-exact"
					and Test.pending_http(s1).is_empty()
					and Test.respond_http(s1, "/todos", { status: 200, headers: [], body: [] }).is_err()
			Err(_) => Bool.False
		}
	pending_ok
		and r_sub.map_ok(|s| Test.model(s).status) == Ok("ok-sub")
		and r_method.map_ok(|s| Test.model(s).status) == Ok("ok-method")
		and r_full.map_ok(|s| Test.model(s).status) == Ok("ok-full")
		and r_miss.is_err()
		and after_exact
}

# fail_http delivers Timeout and NetworkError
expect {
	s0 = Test.send(Test.start(test_app, "idle"), Fetch)
	t = Test.fail_http(s0, "GET", Timeout)
	n = Test.fail_http(s0, "/todos", NetworkError)
	m = Test.fail_http(s0, "/nope", Timeout)
	t.map_ok(|s| Test.model(s).status) == Ok("timeout")
		and n.map_ok(|s| Test.model(s).status) == Ok("network")
		and m.is_err()
}

# advance_time fires Time.after in chronological order
expect {
	s0 = Test.start(test_app, "idle")
	s1 = Test.send(s0, Pause)
	s2 = Test.send(s1, StartDelay(500))
	s3 = Test.send(s2, StartDelay(200))
	pending_before = Test.pending_timers(s3)
	s4 = Test.advance_time(s3, 250)
	s5 = Test.advance_time(s4, 300)
	pending_before == [{ fire_at: 200, kind: After }, { fire_at: 500, kind: After }]
		and Test.model(s4).count == 1
		and Test.model(s4).last_tick == 200
		and Test.pending_timers(s4).len() == 1
		and Test.model(s5).count == 2
		and Test.model(s5).last_tick == 500
		and Test.pending_timers(s5).is_empty()
		and Test.now_ms(s5) == 550
}

# debounce resets on repeat and cancels cleanly
expect {
	s0 = Test.send(Test.start(test_app, "idle"), Pause)
	s1 = Test.send(s0, TypeSearch("a"))
	s2 = Test.advance_time(s1, 200)
	s3 = Test.send(s2, TypeSearch("ab"))
	s4 = Test.advance_time(s3, 200)
	not_yet = Test.model(s4).status == "idle" and Test.pending_timers(s4) == [{ fire_at: 500, kind: Debounce("search") }]
	s5 = Test.advance_time(s4, 100)
	fired_ok = Test.model(s5).status == "searched:ab@500" and Test.pending_timers(s5).is_empty()

	c0 = Test.send(Test.start(test_app, "idle"), Pause)
	c1 = Test.send(c0, TypeSearch("x"))
	c2 = Test.advance_time(c1, 100)
	c3 = Test.send(c2, CancelSearch)
	c4 = Test.advance_time(c3, 500)
	not_yet and fired_ok and Test.model(c4).status == "idle" and Test.pending_timers(c4).is_empty()
}

# advance_time ticks Time.every subscriptions and stops when removed
expect {
	s0 = Test.start(test_app, "idle")
	s1 = Test.advance_time(s0, 2500)
	s2 = Test.advance_time(Test.send(s1, Pause), 3000)
	s3 = Test.advance_time(Test.send(s2, Resume), 1000)
	Test.model(s1).ticks == 2
		and Test.model(s1).last_tick == 2000
		and Test.model(s2).ticks == 2
		and Test.model(s3).ticks == 3
		and Test.model(s3).last_tick == 6500
}

# deliver_sub and tick_sub fire matching subscriptions
expect {
	s0 = Test.start(test_app, "idle")
	s1 = Test.deliver_sub(s0, "joy/navigation/url_changed", Wire.writer({}).str("/about").done())
	s2 = Test.deliver_sub(s1, "joy/port/listen", Wire.writer({}).str("hello").done())
	s3 = Test.advance_time(s2, 400)
	s4 = Test.tick_sub(s3, 1000)
	Test.model(s4).url == "/about"
		and Test.model(s4).port_msg == "hello"
		and Test.model(s4).ticks == 1
		and Test.model(s4).last_tick == 400
}

# chained timers fired during advance_time also run if due before target
expect {
	chain_app = {
		init: |_| (0, [Time.after(100, |_| Step1)]),
		update: |count, msg|
			match msg {
				Step1 => (count + 1, [Time.after(150, |_| Step2)])
				Step2 => (count + 10, [])
			},
		subscriptions: |_| [],
	}
	s = Test.advance_time(Test.start(chain_app, ""), 300)
	Test.model(s) == 11 and Test.now_ms(s) == 300 and Test.pending_timers(s).is_empty()
}

## A replacement retires only the previous call with that key. Cancellation hides even a late reply.
expect {
	session = Test.start(
		{
			init: |_| (
				"idle",
				[
					Http.get("/first", |_| "first").with_key("search"),
					Http.get("/unkeyed", |_| "unkeyed"),
					Http.get("/other", |_| "other").with_key("detail"),
					Http.get("/second", |_| "second").with_key("search"),
				],
			),
			update: |_model, msg| (msg, [Effect.cancel("search")]),
			subscriptions: |_| [],
		},
		"",
	)
	paths = |s| Test.pending_http(s).map(|request| request.uri)
	stopped = Test.send(session, "stop")
	late = Test.respond_http(stopped, "/second", { status: 200, body: [], headers: [] })
	paths(session) == ["/unkeyed", "/other", "/second"]
		and paths(stopped) == ["/unkeyed", "/other"]
		and late.map_ok(Test.model) == Err(NoMatchingRequest("/second"))
		and Test.fail_http(session, "/first", Timeout).map_ok(Test.model) == Err(NoMatchingRequest("/first"))
}

## Timers and HTTP calls share the same key space, even within one effect batch.
expect {
	session = Test.start(
		{
			init: |_| (
				"idle",
				[
					Time.after(5, |_| "cancelled").with_key("stopped"),
					Effect.cancel("stopped"),
					Http.get("/old", |_| "old").with_key("active"),
					Time.after(10, |_| "new").with_key("active"),
					Time.after(15, |_| "old timer").with_key("refresh"),
					Http.get("/new", |_| "refresh").with_key("refresh"),
				],
			),
			update: |_model, msg| (msg, []),
			subscriptions: |_| [],
		},
		"",
	)
	Test.pending_http(session).map(|request| request.uri) == ["/new"]
		and Test.pending_timers(session) == [{ fire_at: 10, kind: After }]
		and Test.model(Test.advance_time(session, 20)) == "new"
}

## Delivering to one source fires all its callbacks in declaration order, even if the first update removes it.
expect {
	first = Sub.listen("example/task", [1], |_| "first")
	second = Sub.listen(
		"example/task",
		[2],
		|bytes| if bytes == [7] {
			"second"
		} else {
			"wrong bytes"
		},
	)
	other = Sub.listen("example/other", [2], |_| "other")
	start = Test.start(
		{
			init: |_| ([], []),
			update: |seen, message| (seen.append(message), []),
			subscriptions: |seen| if seen.is_empty() {
				[first, second, other, second.map(|word| "also ${word}")]
			} else {
				[]
			},
		},
		"",
	)
	target = second.identity()
	received = Test.deliver_sub_exact(start, target, [7])
	late = match received {
		Ok(next) => Test.deliver_sub_exact(next, target, [7])
		Err(error) => Err(error)
	}
	received.map_ok(Test.model) == Ok(["second", "also second"])
		and late.map_ok(Test.model) == Err(NoMatchingSubscription)
		and Test.deliver_sub_exact(start, { ..target, args: [3] }, [7]).map_ok(Test.model) == Err(NoMatchingSubscription)
		and Test.model(Test.deliver_sub(start, target.id, [7])) == ["first", "second", "also second"]
}

## One event with two handlers sends both effects and synchronizes sources
## once. A transient source from the first handler never reaches the host.
expect {
	source = |id| Sub.listen("test/job", [id], |_| Answered)
	program = {
		init: |_| (0.U8, [Effect.send("test/ready", [])]),
		update: |value, Answered| (value + 1, [Effect.send("test/value", [value])]),
		subscriptions: |value| match value {
			0 => [source(0), source(0)]
			_ => [source(value)]
		},
	}
	answer = |run, identity| {
		next = Test.deliver_sub_exact(run.session, identity, [])?
		Ok({ ..run, session: next })
	}
	config = {
		program,
		flags: "",
		steps: [source(0).identity()],
		context: [],
		observe: |events, event| Ok(events.append(event)),
		advance: answer,
	}
	result = Test.replay(config).map_ok(|run| (Test.model(run.session), run.context))
	want = [
		Sent({ id: "test/ready", args: [] }),
		Started(source(0).identity()),
		Sent({ id: "test/value", args: [0.U8] }),
		Sent({ id: "test/value", args: [1.U8] }),
		Started(source(2).identity()),
		Stopped(source(0).identity()),
	]
	late = Test.replay({ ..config, steps: [source(0).identity(), source(0).identity()] }).map_ok(|run| Test.model(run.session))
	result == Ok((2, want)) and late == Err(StepFailed({ index: 1, reason: NoMatchingSubscription }))
}

## A scenario reports errors from either startup or the triggering step.
## An adapter that replaces the session cannot silently lose observations.
expect {
	config = {
		program: test_app,
		flags: "",
		steps: [Inc, Focus("#field")],
		context: {},
		observe: |_, event| match event {
			Sent(_) => Err(UnexpectedSend)
			_ => Ok({})
		},
		advance: |run, msg| Ok({ ..run, session: Test.send(run.session, msg) }),
	}
	observe = |scenario| Test.replay(scenario).map_ok(|run| run.context)
	observe(config) == Err(StepFailed({ index: 1, reason: UnexpectedSend }))
		and observe({ ..config, observe: |_, _| Err(UnexpectedSend) }) == Err(StartupFailed(UnexpectedSend))
		and observe({ ..config, advance: |run, _| Ok({ ..run, session: Test.start(test_app, "") }) }) == Err(SessionReplaced)
}
