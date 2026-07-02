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
    prop_decode_binarizes_nonchardata/0
]).

-export([
    chardata_gen/0,
    nonchardata_gen/0,
    count_term_gen/0,
    phrase_gen/0,
    dtl_locale_gen/0
]).

%% No `-eqwalizer({nowarn_function, ...})` annotations are needed here: `decode/2`
%% carries a precise `-spec` (`{plan(), term()}`), so eqwalizer fully checks each
%% property body against it without a generator-boundary suppression — the
%% structural outcome the project prefers over a nowarn.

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
                {Plan, _LocTerm} ->
                    valid_plan(Plan) orelse
                        ct_fail("prop_decode_is_total bad plan", [Plan, Phrase, Loc]);
                Other ->
                    ct_fail("prop_decode_is_total bad shape", [Other, Phrase, Loc])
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
                {Plan, _LocTerm} when is_tuple(Plan) ->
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

%% Regression guard for the non-integer-count crash path: the plural phrase
%% `{S, {P, N}}` with an arbitrary `N` (float, `undefined`, binary, negative,
%% atom) must always emit an `integer()` count, so erli18n's `is_integer/1`
%% guard can never be reached with a non-integer.
prop_decode_count_is_integer() ->
    ?FORALL(
        {S, P, N, Loc},
        {chardata_gen(), chardata_gen(), count_term_gen(), dtl_locale_gen()},
        begin
            Phrase = {S, {P, N}},
            try erli18n_erlydtl:decode(Phrase, Loc) of
                {{ngettext, _M, _P, Count}, _LocTerm} ->
                    is_integer(Count) orelse
                        ct_fail("prop_decode_count_is_integer ngettext non-integer", [
                            Count, Phrase, Loc
                        ]);
                {{npgettext, _Ctx, _M, _P, Count}, _LocTerm} ->
                    is_integer(Count) orelse
                        ct_fail("prop_decode_count_is_integer npgettext non-integer", [
                            Count, Phrase, Loc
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
                {{gettext, M}, _LocTerm} ->
                    M =:= <<>> orelse
                        ct_fail("prop_decode_binarizes_nonchardata gettext not empty", [
                            M, Phrase, Loc
                        ]);
                {{pgettext, _Ctx, M}, _LocTerm} ->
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

%% The runtime `_(Var)` case: a resolved template value that is NOT chardata —
%% a bare integer, atom, tuple, or map. `unicode:characters_to_binary/1` raises
%% `badarg` on each, so this drives `bin/1`'s try/catch fallback.
nonchardata_gen() ->
    oneof([42, -1, an_atom, {a, b}, #{x => 1}]).

%% An erlydtl `count` expression as it reaches the fun uncoerced: an integer
%% (incl. zero/negative), a float, `undefined` (missing template var), a binary,
%% or a foreign atom. `count/1` must fold every one of these to an `integer()`.
count_term_gen() ->
    oneof([0, 1, 3, -2, 2.5, undefined, ~"3", nan_atom]).

%% A phrase at the `translation_fun` boundary: plain chardata (`{% trans %}` /
%% `{% blocktrans %}`), a non-chardata runtime value (`_(Var)`), or the counted
%% plural tuple `{Singular, {Plural, Count}}`.
phrase_gen() ->
    oneof([
        chardata_gen(),
        nonchardata_gen(),
        {chardata_gen(), {chardata_gen(), count_term_gen()}}
    ]).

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

ct_fail(Label, Args) ->
    ct:pal("~s: ~p~n", [Label, Args]),
    false.
