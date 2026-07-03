%%% =====================================================================
%%% Common Test suite for the optional `erli18n_erlydtl` template bridge,
%%% driven against the REAL erlydtl 0.15.0 compiler (a test-profile dep).
%%%
%%% Each case compiles a small `.dtl` template to its OWN module atom
%%% (distinct per case, to avoid erlydtl reload races) and renders it with
%%% a `translation_fun` built by `erli18n_erlydtl:translation_fun/1`. The
%%% catalog is a pinned `pt_BR` `web.po` written to `priv_dir` and loaded
%%% once in `init_per_suite`; `en` is deliberately NOT loaded so it is the
%%% miss locale, and the application default locale is pinned to `en` so the
%%% option-less fallback path is deterministic. The cases cover all four
%%% gettext families the bridge maps onto — `{% trans %}` (gettext),
%%% `context` (pgettext), counted `{% blocktrans %}` (ngettext), and
%%% `count` + `context` (npgettext) — each on a hit AND a source-echo miss;
%%% the plural boundary (N=0/1/2/3); the deliberate two-form plural fallback
%%% that diverges from native erlydtl; the totality guards (`count(undefined)`
%%% and a non-chardata `_(Var)` value); and every `resolve_locale/1` branch
%%% (binary option, string option, per-process `which_locale/0`, and the
%%% `undefined -> default_locale/0` fallback). Every "translated" `msgstr`
%%% carries erlydtl's own `{{ var }}` markers, so erlydtl still owns
%%% interpolation and auto-escaping while erli18n owns the lookup.
%%% =====================================================================
-module(erli18n_erlydtl_SUITE).

-include_lib("common_test/include/ct.hrl").
-include_lib("stdlib/include/assert.hrl").

-export([all/0, init_per_suite/1, end_per_suite/1]).

-export([
    trans_hit/1,
    trans_miss_source/1,
    context_selects/1,
    pgettext_miss/1,
    blocktrans_interpolates/1,
    plural_zero/1,
    plural_one/1,
    plural_two/1,
    plural_many/1,
    plural_float_selects_by_trunc/1,
    plural_negative_selects_singular/1,
    plural_miss_is_two_form/1,
    context_plural_one/1,
    context_plural_many/1,
    context_plural_miss/1,
    count_undefined_selects_singular/1,
    underscore_nonchardata_no_crash/1,
    string_locale_option/1,
    locale_from_process/1,
    locale_default_fallback/1
]).

-define(DOMAIN, web).

all() ->
    [
        trans_hit,
        trans_miss_source,
        context_selects,
        pgettext_miss,
        blocktrans_interpolates,
        plural_zero,
        plural_one,
        plural_two,
        plural_many,
        plural_float_selects_by_trunc,
        plural_negative_selects_singular,
        plural_miss_is_two_form,
        context_plural_one,
        context_plural_many,
        context_plural_miss,
        count_undefined_selects_singular,
        underscore_nonchardata_no_crash,
        string_locale_option,
        locale_from_process,
        locale_default_fallback
    ].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(erli18n),
    %% Pin the application default locale so the option-less `locale_default_fallback`
    %% case is deterministic regardless of sibling-suite order; `en` has no catalog,
    %% so it is also the miss locale the source-echo cases rely on.
    ok = erli18n:set_default_locale(~"en"),
    %% Write the pinned template-facing catalog to priv_dir and load it under the
    %% `web` domain for `pt_BR` only. `en` is left unloaded on purpose.
    PoPath = filename:join(?config(priv_dir, Config), "web.po"),
    ok = file:write_file(PoPath, web_po()),
    {ok, _} = erli18n_server:ensure_loaded(?DOMAIN, ~"pt_BR", PoPath),
    Config.

end_per_suite(_Config) ->
    _ = application:stop(erli18n),
    ok.

%% =========================
%% `{% trans %}` — gettext (hit + miss)
%% =========================

trans_hit(_Config) ->
    Mod = compile(t_trans(), erlydtl_ct_trans_hit),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assertEqual(~"Bem-vindo", Out),
    ok.

trans_miss_source(_Config) ->
    %% `en` is not loaded: gettext misses and echoes the source msgid, which for
    %% `{% trans %}` is exactly erlydtl's own native fallback.
    Mod = compile(t_trans(), erlydtl_ct_trans_miss),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}, {locale, ~"en"}]),
    ?assertEqual(~"Welcome", Out),
    ok.

%% =========================
%% `{% trans "…" context "…" %}` — pgettext (hit + miss)
%% =========================

context_selects(_Config) ->
    %% `context "menu"` selects the `msgctxt "menu"` entry via pgettext.
    Mod = compile(t_ctx(), erlydtl_ct_ctx),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assertEqual(~"Início", Out),
    ok.

pgettext_miss(_Config) ->
    %% `en` unloaded: pgettext misses and echoes the source msgid ("Home"), the
    %% contextual family's source-echo path (parallel to trans_miss_source).
    Mod = compile(t_ctx(), erlydtl_ct_ctx_miss),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}, {locale, ~"en"}]),
    ?assertEqual(~"Home", Out),
    ok.

%% =========================
%% `{% blocktrans %}` — gettext over the block source, erlydtl interpolates
%% =========================

blocktrans_interpolates(_Config) ->
    %% The msgid IS the block source `Hi {{ name }}`; erli18n returns the
    %% translated `msgstr` (`Olá {{ name }}`) verbatim and erlydtl substitutes
    %% the render context value for `{{ name }}`.
    Mod = compile(t_block(), erlydtl_ct_block),
    Out = render_to_bin(Mod, [{name, ~"Ana"}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assertEqual(~"Olá Ana", Out),
    ok.

%% =========================
%% Counted `{% blocktrans … count … %}` — ngettext (plural boundary + miss)
%% =========================

%% The `pt_BR` catalog declares `Plural-Forms: nplurals=2; plural=(n > 1);`, so the
%% singular form (msgstr[0], "mensagem") is selected for N=0 and N=1, and the plural
%% form (msgstr[1], "mensagens") for N>=2. "mensagem" is not a substring of
%% "mensagens" (they differ at the 8th byte), so the two forms are distinguishable.

plural_zero(_Config) ->
    %% N=0 is below the `n > 1` boundary -> singular.
    Mod = compile(t_count(), erlydtl_ct_plural_zero),
    Out = render_to_bin(Mod, [{items, 0}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assert(contains(Out, ~"mensagem")),
    ?assertNot(contains(Out, ~"mensagens")),
    ok.

plural_one(_Config) ->
    Mod = compile(t_count(), erlydtl_ct_plural_one),
    Out = render_to_bin(Mod, [{items, 1}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assert(contains(Out, ~"mensagem")),
    ?assertNot(contains(Out, ~"mensagens")),
    ok.

plural_two(_Config) ->
    %% N=2 is the exact `n > 1` plural boundary -> plural.
    Mod = compile(t_count(), erlydtl_ct_plural_two),
    Out = render_to_bin(Mod, [{items, 2}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assert(contains(Out, ~"mensagens")),
    ok.

plural_many(_Config) ->
    Mod = compile(t_count(), erlydtl_ct_plural_many),
    Out = render_to_bin(Mod, [{items, 3}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assert(contains(Out, ~"mensagens")),
    ok.

plural_float_selects_by_trunc(_Config) ->
    %% erlydtl passes a float count uncoerced; count/1 selects via trunc/1. items=2.5
    %% -> trunc 2 (> 1) -> PLURAL; items=1.5 -> trunc 1 (not > 1) -> SINGULAR (erlydtl
    %% still interpolates the ORIGINAL float into {{ n }}). Pins the trunc rounding
    %% mode: round/ceil would flip 1.5 to the plural form.
    ModP = compile(t_count(), erlydtl_ct_plural_float_p),
    OutP = render_to_bin(ModP, [{items, 2.5}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assert(contains(OutP, ~"mensagens")),
    ModS = compile(t_count(), erlydtl_ct_plural_float_s),
    OutS = render_to_bin(ModS, [{items, 1.5}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assert(contains(OutS, ~"mensagem")),
    ?assertNot(contains(OutS, ~"mensagens")),
    ok.

plural_negative_selects_singular(_Config) ->
    %% A negative count is kept verbatim; -2 > 1 is false, so the SINGULAR form is
    %% selected. Guards against a count(N) -> abs(N) regression.
    Mod = compile(t_count(), erlydtl_ct_plural_negative),
    Out = render_to_bin(Mod, [{items, -2}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assert(contains(Out, ~"mensagem")),
    ?assertNot(contains(Out, ~"mensagens")),
    ok.

plural_miss_is_two_form(_Config) ->
    %% `en` unloaded: ngettext misses and echoes the count-appropriate msgid. For
    %% N=3 that is the PLURAL source ("messages"). This is the bridge's intentional
    %% two-form fallback and a DELIBERATE divergence from native erlydtl, which
    %% would render the singular block ("message") for any count.
    Mod = compile(t_count(), erlydtl_ct_plural_miss),
    Out = render_to_bin(Mod, [{items, 3}], [{translation_fun, tfun()}, {locale, ~"en"}]),
    ?assert(contains(Out, ~"messages")),
    ok.

%% =========================
%% `{% blocktrans count … context … %}` — npgettext (hit singular/plural + miss)
%% =========================

context_plural_one(_Config) ->
    %% npgettext hit, N=1 -> the context-specific singular msgstr.
    Mod = compile(t_ctx_count(), erlydtl_ct_ctx_plural_one),
    Out = render_to_bin(Mod, [{items, 1}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assertEqual(~"1 nota", Out),
    ok.

context_plural_many(_Config) ->
    %% npgettext hit, N=3 -> the context-specific plural msgstr.
    Mod = compile(t_ctx_count(), erlydtl_ct_ctx_plural_many),
    Out = render_to_bin(Mod, [{items, 3}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assertEqual(~"3 notas", Out),
    ok.

context_plural_miss(_Config) ->
    %% npgettext miss: echoes the count-appropriate source, the plural msgid for N=3.
    Mod = compile(t_ctx_count(), erlydtl_ct_ctx_plural_miss),
    Out = render_to_bin(Mod, [{items, 3}], [{translation_fun, tfun()}, {locale, ~"en"}]),
    ?assertEqual(~"3 notes", Out),
    ok.

%% =========================
%% Totality guards — the fun is total over term(), so erlydtl never crashes
%% =========================

count_undefined_selects_singular(_Config) ->
    %% The `items` variable is missing, so erlydtl resolves the count to
    %% `undefined`. `count(undefined)` normalizes to 1 (singular) rather than
    %% reaching — and crashing — erli18n's `is_integer/1` guard: render is total
    %% AND the singular form is selected (not merely "does not crash").
    Mod = compile(t_count(), erlydtl_ct_count_undef),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assert(contains(Out, ~"mensagem")),
    ?assertNot(contains(Out, ~"mensagens")),
    ok.

underscore_nonchardata_no_crash(_Config) ->
    %% A runtime `_(Var)` value can be any term: here `thing` resolves to the
    %% integer 42, which is NOT chardata. `bin/1` maps it to the empty binary
    %% instead of letting `unicode:characters_to_binary/1` raise, so the fun stays
    %% total and render returns `{ok, _}`. The exact `<<>>` binarization is pinned
    %% precisely by the property suite; here the E2E invariant is only totality —
    %% the `<<>>` key then hits gettext's empty-msgid = header convention, an
    %% erli18n contract orthogonal to the bridge, so we do not assert its value.
    Mod = compile(t_us(), erlydtl_ct_us_nonchardata),
    Result = Mod:render([{thing, 42}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assertMatch({ok, _}, Result),
    ok.

%% =========================
%% resolve_locale/1 branches: string option, per-process, and default fallback
%% =========================

string_locale_option(_Config) ->
    %% The erlydtl idiom `{locale, "pt_BR"}` (a STRING, not a binary):
    %% resolve_locale/1 binarizes it via the `is_list` branch, so it resolves the
    %% same catalog as the binary form.
    Mod = compile(t_trans(), erlydtl_ct_string_locale),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}, {locale, "pt_BR"}]),
    ?assertEqual(~"Bem-vindo", Out),
    ok.

locale_from_process(_Config) ->
    %% With no `{locale, _}` render option, erlydtl hands the fun its default atom
    %% `default`; resolve_locale/1 falls back to `which_locale/0`, which the process
    %% set via `setlocale/1`. This is the zero-config path the Cowboy/Elli middleware
    %% composes with. Each CT case runs in its own process, so this per-process
    %% `setlocale/1` does not leak to other cases.
    ok = erli18n:setlocale(~"pt_BR"),
    Mod = compile(t_trans(), erlydtl_ct_locale_proc),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}]),
    ?assertEqual(~"Bem-vindo", Out),
    ok.

locale_default_fallback(_Config) ->
    %% No `{locale, _}` option AND no prior `setlocale/1` in this fresh case
    %% process: resolve_locale/1 sees `which_locale/0 = undefined` and falls back to
    %% `default_locale/0` (pinned to `en` in init_per_suite). `en` is unloaded, so
    %% the msgid is echoed.
    ?assertEqual(undefined, erli18n:which_locale()),
    Mod = compile(t_trans(), erlydtl_ct_locale_default),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}]),
    ?assertEqual(~"Welcome", Out),
    ok.

%% =========================
%% Templates (compiled to a distinct module atom per case)
%% =========================

t_trans() -> ~"{% trans \"Welcome\" %}".
t_ctx() -> ~"{% trans \"Home\" context \"menu\" %}".
t_block() -> ~"{% blocktrans %}Hi {{ name }}{% endblocktrans %}".
t_count() ->
    ~"{% blocktrans count n=items %}{{ n }} message{% plural %}{{ n }} messages{% endblocktrans %}".
t_ctx_count() ->
    ~"{% blocktrans count n=items context \"inbox\" %}{{ n }} note{% plural %}{{ n }} notes{% endblocktrans %}".
t_us() -> ~"{{ _(thing) }}".

%% =========================
%% Helpers
%% =========================

%% The bridge fun, bound once to the `web` domain (build ONCE, reuse — the
%% documented usage).
tfun() ->
    erli18n_erlydtl:translation_fun(?DOMAIN).

%% Compile a template binary to a runtime module. erlydtl returns the module as
%% either `{ok, M}` or `{ok, M, Warnings}`; render is then invoked through the
%% returned atom `M` (a variable, so no compile-time reference to a not-yet-
%% generated module).
compile(Template, Module) ->
    case erlydtl:compile_template(Template, Module) of
        {ok, M} -> M;
        {ok, M, _Warnings} -> M
    end.

render_to_bin(Mod, Ctx, Opts) ->
    case Mod:render(Ctx, Opts) of
        {ok, Io} -> iolist_to_binary(Io)
    end.

contains(Haystack, Needle) ->
    binary:match(Haystack, Needle) =/= nomatch.

%% The pinned template-facing `web` catalog (pt_BR). Authored in erlydtl's
%% `{{ var }}` dialect (NOT erli18n's `%{var}`), with the CLDR-relevant
%% `Plural-Forms` and a UTF-8 `Content-Type` header the loader requires. The
%% `\\n` sequences are the PO format's literal in-string newline escapes inside
%% the header value; the trailing `\n` on each element is the real line break.
web_po() ->
    iolist_to_binary([
        ~"msgid \"\"\n",
        ~"msgstr \"\"\n",
        ~"\"Content-Type: text/plain; charset=UTF-8\\n\"\n",
        ~"\"Plural-Forms: nplurals=2; plural=(n > 1);\\n\"\n",
        ~"\n",
        ~"msgid \"Welcome\"\n",
        ~"msgstr \"Bem-vindo\"\n",
        ~"\n",
        ~"msgctxt \"menu\"\n",
        ~"msgid \"Home\"\n",
        ~"msgstr \"Início\"\n",
        ~"\n",
        ~"msgid \"Hi {{ name }}\"\n",
        ~"msgstr \"Olá {{ name }}\"\n",
        ~"\n",
        ~"msgid \"{{ n }} message\"\n",
        ~"msgid_plural \"{{ n }} messages\"\n",
        ~"msgstr[0] \"{{ n }} mensagem\"\n",
        ~"msgstr[1] \"{{ n }} mensagens\"\n",
        ~"\n",
        ~"msgctxt \"inbox\"\n",
        ~"msgid \"{{ n }} note\"\n",
        ~"msgid_plural \"{{ n }} notes\"\n",
        ~"msgstr[0] \"{{ n }} nota\"\n",
        ~"msgstr[1] \"{{ n }} notas\"\n"
    ]).
