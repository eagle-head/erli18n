%%% =====================================================================
%%% Common Test suite for the optional `erli18n_erlydtl` template bridge,
%%% driven against the REAL erlydtl 0.15.0 compiler (a test-profile dep).
%%%
%%% Each case compiles a small `.dtl` template to its OWN module atom
%%% (distinct per case, to avoid erlydtl reload races) and renders it with
%%% a `translation_fun` built by `erli18n_erlydtl:translation_fun/1`. The
%%% catalog is a pinned `pt_BR` `web.po` written to `priv_dir` and loaded
%%% once in `init_per_suite`; `en` is deliberately NOT loaded so it is the
%%% miss locale. The cases cover the four gettext families the bridge maps
%%% onto (`{% trans %}`, `context`, counted `{% blocktrans %}`, runtime
%%% `_(Var)`), the source-echo miss path, the deliberate two-form plural
%%% fallback that diverges from native erlydtl, the totality guards
%%% (`count(undefined)` and a non-chardata `_(Var)` value), and the
%%% zero-config `which_locale/0` path. Every "translated" `msgstr` carries
%%% erlydtl's own `{{ var }}` markers, so erlydtl still owns interpolation
%%% and auto-escaping while erli18n owns the lookup.
%%% =====================================================================
-module(erli18n_erlydtl_SUITE).

-include_lib("common_test/include/ct.hrl").
-include_lib("stdlib/include/assert.hrl").

-export([all/0, init_per_suite/1, end_per_suite/1]).

-export([
    trans_hit/1,
    trans_miss_source/1,
    context_selects/1,
    blocktrans_interpolates/1,
    plural_one/1,
    plural_many/1,
    plural_miss_is_two_form/1,
    count_undefined_no_crash/1,
    underscore_nonchardata_no_crash/1,
    locale_from_process/1
]).

-define(DOMAIN, web).

all() ->
    [
        trans_hit,
        trans_miss_source,
        context_selects,
        blocktrans_interpolates,
        plural_one,
        plural_many,
        plural_miss_is_two_form,
        count_undefined_no_crash,
        underscore_nonchardata_no_crash,
        locale_from_process
    ].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(erli18n),
    %% Write the pinned template-facing catalog to priv_dir and load it under
    %% the `web` domain for `pt_BR` only. `en` is left unloaded on purpose so
    %% the miss/source-echo path is observable.
    PoPath = filename:join(?config(priv_dir, Config), "web.po"),
    ok = file:write_file(PoPath, web_po()),
    {ok, _} = erli18n_server:ensure_loaded(?DOMAIN, ~"pt_BR", PoPath),
    Config.

end_per_suite(_Config) ->
    _ = application:stop(erli18n),
    ok.

%% =========================
%% Simple `{% trans %}` — gettext
%% =========================

trans_hit(_Config) ->
    %% pt_BR catalog hit: the msgid is looked up and the msgstr returned.
    Mod = compile(t_trans(), erlydtl_ct_trans_hit),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assertEqual(~"Bem-vindo", Out),
    ok.

trans_miss_source(_Config) ->
    %% `en` is not loaded: gettext misses and echoes the source msgid, which
    %% for `{% trans %}` is exactly erlydtl's own native fallback.
    Mod = compile(t_trans(), erlydtl_ct_trans_miss),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}, {locale, ~"en"}]),
    ?assertEqual(~"Welcome", Out),
    ok.

%% =========================
%% `{% trans "…" context "…" %}` — pgettext
%% =========================

context_selects(_Config) ->
    %% The `context "menu"` selects the `msgctxt "menu"` entry via pgettext,
    %% distinct from any context-less "Home".
    Mod = compile(t_ctx(), erlydtl_ct_ctx),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assertEqual(~"Início", Out),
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
%% Counted `{% blocktrans … count … %}` — ngettext
%% =========================

plural_one(_Config) ->
    %% count=1 selects the singular form: "1 mensagem" (note the trailing "m").
    Mod = compile(t_count(), erlydtl_ct_plural_one),
    Out = render_to_bin(Mod, [{items, 1}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    %% "mensagem" is not a substring of "mensagens" (they differ at the 8th
    %% byte), so this pair of asserts pins the singular form exactly.
    ?assert(contains(Out, ~"mensagem")),
    ?assertNot(contains(Out, ~"mensagens")),
    ok.

plural_many(_Config) ->
    %% count=3 selects the plural form (pt_BR rule `n > 1`): "3 mensagens".
    Mod = compile(t_count(), erlydtl_ct_plural_many),
    Out = render_to_bin(Mod, [{items, 3}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assert(contains(Out, ~"mensagens")),
    ok.

plural_miss_is_two_form(_Config) ->
    %% `en` unloaded: ngettext misses and echoes the count-appropriate msgid.
    %% For count=3 that is the PLURAL source ("messages"). This is the bridge's
    %% intentional 2-form fallback and a DELIBERATE divergence from native
    %% erlydtl, which would render the singular block ("message") for any count.
    Mod = compile(t_count(), erlydtl_ct_plural_miss),
    Out = render_to_bin(Mod, [{items, 3}], [{translation_fun, tfun()}, {locale, ~"en"}]),
    ?assert(contains(Out, ~"messages")),
    ok.

%% =========================
%% Totality guards — the fun is total over term(), so erlydtl never crashes
%% =========================

count_undefined_no_crash(_Config) ->
    %% The `items` variable is missing, so erlydtl resolves the count to
    %% `undefined`. `count(undefined)` normalizes to 1 (singular) rather than
    %% reaching — and crashing — erli18n's `is_integer/1` guard: render is
    %% total and returns `{ok, _}` with no function_clause.
    Mod = compile(t_count(), erlydtl_ct_count_undef),
    Result = Mod:render([], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assertMatch({ok, _}, Result),
    ok.

underscore_nonchardata_no_crash(_Config) ->
    %% A runtime `_(Var)` value can be any term: here `thing` resolves to the
    %% integer 42, which is NOT chardata. `bin/1`'s try-guard maps it to the
    %% empty binary instead of letting `unicode:characters_to_binary/1` raise,
    %% so render stays total and returns `{ok, _}`.
    Mod = compile(t_us(), erlydtl_ct_us_nonchardata),
    Result = Mod:render([{thing, 42}], [{translation_fun, tfun()}, {locale, ~"pt_BR"}]),
    ?assertMatch({ok, _}, Result),
    ok.

%% =========================
%% Zero-config locale via the per-process state
%% =========================

locale_from_process(_Config) ->
    %% With no `{locale, _}` render option, erlydtl hands the fun its default
    %% atom `default`; `resolve_locale/1` falls back to `which_locale/0`, which
    %% the process set via `setlocale/1`. This is the zero-config path the
    %% Cowboy/Elli middleware composes with. Each CT case runs in its own
    %% process, so this per-process `setlocale/1` does not leak to other cases.
    ok = erli18n:setlocale(~"pt_BR"),
    Mod = compile(t_trans(), erlydtl_ct_locale_proc),
    Out = render_to_bin(Mod, [], [{translation_fun, tfun()}]),
    ?assertEqual(~"Bem-vindo", Out),
    ok.

%% =========================
%% Templates (compiled to a distinct module atom per case)
%% =========================

t_trans() -> ~"{% trans \"Welcome\" %}".
t_ctx() -> ~"{% trans \"Home\" context \"menu\" %}".
t_block() -> ~"{% blocktrans %}Hi {{ name }}{% endblocktrans %}".
t_count() ->
    ~"{% blocktrans count n=items %}{{ n }} message{% plural %}{{ n }} messages{% endblocktrans %}".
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
        ~"msgstr[1] \"{{ n }} mensagens\"\n"
    ]).
