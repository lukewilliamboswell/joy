## A value paired with a caller-chosen identity and a monotonic revision counter.
##
## `Versioned` is opaque (`::`) so every mutation goes through `update`,
## `update_try`, or `replace` and advances `rev` automatically. Paired with
## [Html.memo] or [Lazy.versioned], Joy's host retains only `(id, rev)` instead
## of capturing the inner collection in the previous view tree, so `List` and
## `Dict` values keep refcount 1 and mutate in place during `update`.
Versioned(a) :: { id : U64, rev : U64, value : a }.{

	## Wrap `val` under a distinct `slot_id` starting at revision `0`.
	##
	## Give distinct `Versioned` values distinct `id`s so switching between two
	## fresh values both at `rev == 0` never collides in the memo cache.
	init : U64, a -> Versioned(a)
	init = |slot_id, val| Versioned.({ id: slot_id, rev: 0, value: val })

	## Transform the inner value and advance `rev` by 1. When the wrapper and
	## its inner collection are uniquely owned (refcount 1), `f` mutates in
	## place without an O(N) copy.
	update : Versioned(a), (a -> a) -> Versioned(a)
	update = |Versioned.({ id: i, rev: r, value: v }), f| Versioned.({ id: i, rev: r + 1, value: f(v) })

	## Fallible version of [Versioned.update]: advances `rev` only on `Ok`.
	update_try : Versioned(a), (a -> Try(a, err)) -> Try(Versioned(a), err)
	update_try = |Versioned.({ id: i, rev: r, value: v }), f| {
		next = f(v)?
		Ok(Versioned.({ id: i, rev: r + 1, value: next }))
	}

	## Replace the inner value wholesale while preserving `id` and advancing `rev`.
	replace : Versioned(a), a -> Versioned(a)
	replace = |Versioned.({ id: i, rev: r, .. }), next| Versioned.({ id: i, rev: r + 1, value: next })

	## A lightweight token holding `(id, rev)` without the inner value, so a
	## caller can extract and mutate `value` directly without a higher-order
	## closure and then re-seal it with [Versioned.commit].
	Token :: { id : U64, rev : U64 }

	## Extract `(value, token)` so direct mutations preserve refcount-1 even
	## without higher-order specialization.
	take : Versioned(a) -> (a, Token)
	take = |Versioned.({ id: i, rev: r, value: v })| (v, Token.({ id: i, rev: r }))

	## Re-seal a mutated value with its [Token], advancing `rev` by 1.
	commit : Token, a -> Versioned(a)
	commit = |Token.({ id: i, rev: r }), next| Versioned.({ id: i, rev: r + 1, value: next })

	## The stable identity of this `Versioned` container.
	id : Versioned(a) -> U64
	id = |Versioned.({ id: i, .. })| i

	## The monotonic revision counter, incremented on every write.
	rev : Versioned(a) -> U64
	rev = |Versioned.({ rev: r, .. })| r

	## Read the current inner value.
	value : Versioned(a) -> a
	value = |Versioned.({ value: v, .. })| v
}

## Writes advance rev monotonically while preserving id; failed update_try leaves rev unchanged.
expect {
	v0 : Versioned(List(I64))
	v0 = Versioned.init(7, [10, 20])
	v1 = v0.update(|items| items.append(30))
	v2 = v1.replace([99])
	bad : Try(Versioned(List(I64)), [Rejected])
	bad = v2.update_try(|_| Err(Rejected))
	Str.inspect({
		v0: (v0.id(), v0.rev(), v0.value()),
		v1: (v1.id(), v1.rev(), v1.value()),
		v2: (v2.id(), v2.rev(), v2.value()),
		bad,
	}) == Str.inspect({
		v0: (7.U64, 0.U64, [10.I64, 20.I64]),
		v1: (7.U64, 1.U64, [10.I64, 20.I64, 30.I64]),
		v2: (7.U64, 2.U64, [99.I64]),
		bad: Err(Rejected),
	})
}
