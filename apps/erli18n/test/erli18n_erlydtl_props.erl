%%% =====================================================================
%%% Property-based tests for `erli18n_erlydtl` — the pure `decode/2` seam
%%% of the erlydtl bridge (the `(Phrase, Locale) -> {Plan, LocTerm}` mapping
%%% erlydtl drives at render time). All properties exercise the exported
%%% `decode/2` directly, so they need NEITHER erlydtl NOR a running erli18n.
%%%
%%% Properties:
%%%   * prop_decode_is_total — over arbitrary `phrase()` and `dtl_locale()`,
%%%     `decode/2` never raises and returns `{Plan, _}` where `Plan`'s first
%%%     element is one of `gettext | pgettext | ngettext | npgettext`, every
%%%     msgid/context element is a `binary()`, and (for the n-family) the count
%%%     element is an `integer()`.
%%%   * prop_decode_family_by_shape — the selected family is a pure function of
%%%     the argument shapes: a `{_, {_, _}}` phrase selects the n-family, a bare
%%%     phrase the singular family; a `{_, Ctx}` locale selects the p-family, a
%%%     bare locale the non-p family.
%%%   * prop_decode_count_is_integer — for the plural phrase `{S, {P, N}}` with
%%%     an arbitrary (float/`undefined`/binary/negative/atom) `N`, the emitted
%%%     count is ALWAYS an `integer()` — a regression guard for the
%%%     non-integer-count crash path in erli18n's `is_integer/1` guard.
%%%   * prop_decode_binarizes_nonchardata — for a NON-chardata phrase (the
%%%     runtime `_(Var)` case: a bare integer/atom/tuple/map), `decode/2` still
%%%     returns a `binary()` msgid and never raises — a regression guard for the
%%%     `badarg`-on-non-chardata path in `unicode:characters_to_binary/1`.
%%% =====================================================================
-module(erli18n_erlydtl_props).

-include_lib("proper/include/proper.hrl").

-export([
    prop_decode_is_total/0,
    prop_decode_family_by_shape/0,
    prop_decode_count_is_integer/0,
    prop_decode_binarizes_nonchardata/0,
    prop_decode_invalid_list_empty/0,
    prop_fun_total_binary/0
]).

-export([
    chardata_gen/0,
    nonchardata_gen/0,
    invalid_list_gen/0,
    count_term_gen/0,
    phrase_gen/0,
    fun_phrase_gen/0,
    dtl_locale_gen/0
]).

%% No `-eqwalizer({nowarn_function, ...})` annotations are needed here: `decode/2`
%% carries a precise `-spec` (`plan()`), so eqwalizer fully checks each property
%% body against it without a generator-boundary suppression — the structural
%% outcome the project prefers over a nowarn.

%% =========================
%% Properties
%% =========================

%% Totality + output well-formedness: `decode/2` is a total function over
%% `term()` that always yields a valid `plan()` with binarized msgids/contexts
%% and (for the n-family) an integer count.
prop_decode_is_total() ->
    ?FORALL(
        {Phrase, Loc},
        {phrase_gen(), dtl_locale_gen()},
        begin
            try erli18n_erlydtl:decode(Phrase, Loc) of
                Plan ->
                    valid_plan(Plan) orelse
                        ct_fail("prop_decode_is_total invalid plan", [Plan, Phrase, Loc])
            catch
                Class:Reason:Stack ->
                    ct_fail("prop_decode_is_total crashed", [Class, Reason, Stack, Phrase, Loc])
            end
        end
    ).

%% The family is a pure function of the argument shapes. The expected tag is
%% computed independently of `decode/2` (from the phrase's plural shape and the
%% locale's context shape) and must equal the tag `decode/2` selects.
prop_decode_family_by_shape() ->
    ?FORALL(
        {Phrase, Loc},
        {phrase_gen(), dtl_locale_gen()},
        begin
            Expected = expected_tag(Phrase, Loc),
            try erli18n_erlydtl:decode(Phrase, Loc) of
                Plan when is_tuple(Plan) ->
                    element(1, Plan) =:= Expected orelse
                        ct_fail(
                            "prop_decode_family_by_shape wrong family",
                            [Expected, Plan, Phrase, Loc]
                        );
                Other ->
                    ct_fail("prop_decode_family_by_shape bad shape", [Other, Phrase, Loc])
            catch
                Class:Reason:Stack ->
                    ct_fail(
                        "prop_decode_family_by_shape crashed",
                        [Class, Reason, Stack, Phrase, Loc]
                    )
            end
        end
    ).

%% Regression guard for count normalization: the plural phrase `{S, {P, N}}` with
%% an arbitrary `N` (float, `undefined`, binary, negative, atom) must emit exactly
%% the NORMALIZED count — an integer kept verbatim, a float via `trunc/1`, anything
%% else `1` — so erli18n's `is_integer/1` guard can never be reached with a
%% non-integer AND the selected plural form is correct. Asserting the exact value
%% (not merely `is_integer/1`) kills the `trunc -> round/ceil/floor` and the
%% `is_integer(N) -> N` -> `abs(N)` mutants a weaker oracle would let survive.
prop_decode_count_is_integer() ->
    ?FORALL(
        {S, P, N, Loc},
        {chardata_gen(), chardata_gen(), count_term_gen(), dtl_locale_gen()},
        begin
            Phrase = {S, {P, N}},
            Want = expected_count(N),
            try erli18n_erlydtl:decode(Phrase, Loc) of
                {ngettext, _M, _P, Count} ->
                    Count =:= Want orelse
                        ct_fail("prop_decode_count_is_integer ngettext wrong count", [
                            Count, Want, Phrase, Loc
                        ]);
                {npgettext, _Ctx, _M, _P, Count} ->
                    Count =:= Want orelse
                        ct_fail("prop_decode_count_is_integer npgettext wrong count", [
                            Count, Want, Phrase, Loc
                        ]);
                Other ->
                    ct_fail("prop_decode_count_is_integer unexpected plan", [Other, Phrase, Loc])
            catch
                Class:Reason:Stack ->
                    ct_fail(
                        "prop_decode_count_is_integer crashed",
                        [Class, Reason, Stack, Phrase, Loc]
                    )
            end
        end
    ).

%% Regression guard for the badarg-on-non-chardata path: a runtime `_(Var)`
%% phrase can be any non-chardata term (integer/atom/tuple/map). `decode/2` must
%% not raise, and `bin/1` maps every such term to the EMPTY binary (`bin(_Other)`),
%% so the emitted msgid is exactly `<<>>` — asserting `<<>>` (not merely
%% `is_binary/1`) pins the documented behavior and catches a regression that
%% mapped a non-chardata term to a non-empty key.
prop_decode_binarizes_nonchardata() ->
    ?FORALL(
        {Phrase, Loc},
        {nonchardata_gen(), dtl_locale_gen()},
        begin
            try erli18n_erlydtl:decode(Phrase, Loc) of
                {gettext, M} ->
                    M =:= <<>> orelse
                        ct_fail("prop_decode_binarizes_nonchardata gettext not empty", [
                            M, Phrase, Loc
                        ]);
                {pgettext, _Ctx, M} ->
                    M =:= <<>> orelse
                        ct_fail("prop_decode_binarizes_nonchardata pgettext not empty", [
                            M, Phrase, Loc
                        ]);
                Other ->
                    ct_fail("prop_decode_binarizes_nonchardata unexpected plan", [
                        Other, Phrase, Loc
                    ])
            catch
                Class:Reason:Stack ->
                    ct_fail(
                        "prop_decode_binarizes_nonchardata crashed",
                        [Class, Reason, Stack, Phrase, Loc]
                    )
            end
        end
    ).

%% Regression guard for `from_chardata/1`'s error paths: a list `_(Var)` value that
%% either RAISES `badarg` (a non-chardata element / improper list) or RETURNS an
%% `{error,_,_}` tuple (bad encoding) in `unicode:characters_to_binary/3` must still
%% decode to a `<<>>` msgid and never raise. Exercises BOTH the `catch` arm (the
%% render-crash guard erlydtl cannot contain) and the `_NonBinary` error-tuple
%% clause, with an exact `<<>>` oracle.
prop_decode_invalid_list_empty() ->
    ?FORALL(
        {L, Loc},
        {invalid_list_gen(), dtl_locale_gen()},
        begin
            try erli18n_erlydtl:decode(L, Loc) of
                {gettext, M} ->
                    M =:= <<>> orelse
                        ct_fail("prop_decode_invalid_list_empty gettext not empty", [M, L, Loc]);
                {pgettext, _Ctx, M} ->
                    M =:= <<>> orelse
                        ct_fail("prop_decode_invalid_list_empty pgettext not empty", [M, L, Loc]);
                Other ->
                    ct_fail("prop_decode_invalid_list_empty unexpected plan", [Other, L, Loc])
            catch
                Class:Reason:Stack ->
                    ct_fail("prop_decode_invalid_list_empty crashed", [Class, Reason, Stack, L, Loc])
            end
        end
    ).

%% Full-fun TOTALITY (requires erli18n started — the property runner does so). Over
%% every phrase shape — INCLUDING a badarg-raising list — and every locale shape,
%% the fun from `translation_fun/1` returns a `binary()` and never raises out of
%% erlydtl's throw-only try. This quantifies `run/3` + `resolve_locale/1` +
%% `from_chardata/1`'s catch, which the pure `decode/2` properties never reach. The
%% `web` domain is deliberately unloaded, so every lookup misses and echoes a binary
%% msgid — totality holds without a catalog.
prop_fun_total_binary() ->
    F = erli18n_erlydtl:translation_fun(web),
    ?FORALL(
        {Phrase, Loc},
        {fun_phrase_gen(), dtl_locale_gen()},
        begin
            try F(Phrase, Loc) of
                R when is_binary(R) -> true;
                Other -> ct_fail("prop_fun_total_binary non-binary", [Other, Phrase, Loc])
            catch
                Class:Reason:Stack ->
                    ct_fail("prop_fun_total_binary crashed", [Class, Reason, Stack, Phrase, Loc])
            end
        end
    ).

%% =========================
%% Generators
%% =========================

%% Valid erlydtl chardata a `{% trans %}` / `{% blocktrans %}` literal arrives
%% as: the empty binary (an empty msgid), binaries (with `{{ var }}` markers
%% intact), a codepoint list, a deep iolist, AND invalid-encoding chardata (a lone
%% surrogate, an out-of-range codepoint) so `bin/1`'s encoding-error fallback is
%% exercised.
chardata_gen() ->
    oneof([
        ~"",
        ~"Welcome",
        ~"Hi {{ name }}",
        "Home",
        ["Hi ", ~"there", [$!]],
        [16#D800],
        [16#110000]
    ]).

%% The runtime `_(Var)` case: a resolved template value that is NOT chardata and
%% NOT a list — a bare integer, atom, tuple, or map. These hit `bin(_Other)`
%% directly (they never enter `unicode:characters_to_binary/1`) and must map to
%% `<<>>`.
nonchardata_gen() ->
    oneof([42, -1, an_atom, {a, b}, #{x => 1}]).

%% A runtime `_(Var)` value that IS a list but is NOT valid chardata: a list with a
%% non-chardata element (a tuple/atom), PLUS the invalid-encoding lists. The first
%% three make `unicode:characters_to_binary/3` RAISE `badarg` — the ONLY inputs that
%% exercise `from_chardata/1`'s `catch` arm, the render-crash guard erlydtl cannot
%% contain (it calls the fun outside its throw-only try); the last two RETURN an
%% `{error,_,_}` tuple. Every one must map to `<<>>`, so this generator pins both the
%% catch and the error-tuple branches. (An improper list like `[$a | $b]` also
%% raises, but the literal is rejected by eqwalizer's list typing; a tuple element
%% reaches the identical badarg path.)
invalid_list_gen() ->
    oneof([
        [{a, b}],
        [an_atom],
        ["ok", {a, b}],
        [16#D800],
        [16#110000]
    ]).

%% An erlydtl `count` expression as it reaches the fun uncoerced: an integer
%% (incl. zero/negative), a float, `undefined` (missing template var), a binary,
%% or a foreign atom. `count/1` must fold every one of these to an `integer()`.
count_term_gen() ->
    oneof([0, 1, 3, -2, 1.5, 2.5, -2.5, undefined, ~"3", nan_atom]).

%% A phrase at the `translation_fun` boundary: plain chardata (`{% trans %}` /
%% `{% blocktrans %}`), a non-chardata runtime value (`_(Var)`), or the counted
%% plural tuple `{Singular, {Plural, Count}}`.
phrase_gen() ->
    oneof([
        chardata_gen(),
        nonchardata_gen(),
        {chardata_gen(), {chardata_gen(), count_term_gen()}}
    ]).

%% A phrase for the FULL-fun totality property: every `phrase_gen()` shape PLUS a
%% badarg-raising / invalid-encoding list, so the fun is quantified over the whole
%% trust boundary including the input class that reaches `from_chardata/1`'s catch.
fun_phrase_gen() ->
    oneof([phrase_gen(), invalid_list_gen()]).

%% The erlydtl `locale` second argument: a binary/string bare locale, erlydtl's
%% default atom `default`, a foreign atom, or the `{Locale, Context}` pair a tag
%% with `context "…"` produces (context observed as a string OR a binary).
dtl_locale_gen() ->
    oneof([
        ~"pt_BR",
        ~"en",
        "pt_BR",
        default,
        junk_atom,
        {~"pt_BR", "menu"},
        {~"pt_BR", ~"menu"}
    ]).

%% =========================
%% Helpers
%% =========================

%% A `plan()` is well-formed iff its tag is one of the four gettext families,
%% every msgid/context element is a `binary()`, and the n-family count is an
%% `integer()`. Total over `term()` so an unexpected shape returns `false`
%% (the property then fails via `ct_fail`) instead of raising.
-spec valid_plan(term()) -> boolean().
valid_plan({gettext, M}) ->
    is_binary(M);
valid_plan({pgettext, C, M}) ->
    is_binary(C) andalso is_binary(M);
valid_plan({ngettext, M, P, N}) ->
    is_binary(M) andalso is_binary(P) andalso is_integer(N);
valid_plan({npgettext, C, M, P, N}) ->
    is_binary(C) andalso is_binary(M) andalso is_binary(P) andalso is_integer(N);
valid_plan(_Other) ->
    false.

%% The family `decode/2` MUST select, derived purely from the argument shapes:
%% a plural-shaped phrase picks the n-family, a context-shaped locale picks the
%% p-family, independently.
-spec expected_tag(term(), term()) -> gettext | pgettext | ngettext | npgettext.
expected_tag(Phrase, Loc) ->
    case {is_plural_shape(Phrase), is_context_locale(Loc)} of
        {true, true} -> npgettext;
        {true, false} -> ngettext;
        {false, true} -> pgettext;
        {false, false} -> gettext
    end.

%% A plural phrase is the `{Singular, {Plural, Count}}` tuple — a 2-tuple whose
%% second element is itself a 2-tuple — exactly `decode/2`'s first-argument
%% discriminator.
-spec is_plural_shape(term()) -> boolean().
is_plural_shape({_S, {_P, _N}}) -> true;
is_plural_shape(_Other) -> false.

%% A context locale is any `{Locale, Context}` 2-tuple — exactly `decode/2`'s
%% second-argument discriminator.
-spec is_context_locale(term()) -> boolean().
is_context_locale({_Loc, _Ctx}) -> true;
is_context_locale(_Other) -> false.

%% The integer `erli18n_erlydtl:count/1` must produce for a raw erlydtl count term:
%% an integer verbatim, a float truncated toward zero, anything else the singular
%% index 1. Mirrors the production clause so the property pins the exact value.
-spec expected_count(term()) -> integer().
expected_count(N) when is_integer(N) -> N;
expected_count(N) when is_float(N) -> trunc(N);
expected_count(_Other) -> 1.

ct_fail(Label, Args) ->
    ct:pal("~s: ~p~n", [Label, Args]),
    false.
