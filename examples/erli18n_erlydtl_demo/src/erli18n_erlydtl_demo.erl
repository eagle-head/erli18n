-module(erli18n_erlydtl_demo).

-moduledoc """
Runs the `erli18n_erlydtl` bridge end to end against the real erlydtl compiler.

`run/0` builds one `translation_fun` bound to the `web` domain, compiles a single
template that exercises every tag the bridge maps, and renders it in `pt_BR`, `es`,
and `en`. `pt_BR` and `es` have catalogs (loaded at boot by
`erli18n_erlydtl_demo_app`); `en` has none, so it demonstrates the miss -> source
fallback — each tag renders its raw English msgid, with erlydtl still doing the
`{{ var }}` interpolation.

The template combines the mappings the bridge supports:

- `{% trans "Welcome" %}` -> `erli18n:gettext/3`
- `{% trans "Home" context "menu" %}` -> `erli18n:pgettext/4`
- `{% blocktrans %}Hi {{ name }}{% endblocktrans %}` -> `erli18n:gettext/3` (the
  msgid keeps the `{{ name }}` marker; the catalog `msgstr` carries it too, and
  erlydtl substitutes and escapes the render-context *value*)
- `{% blocktrans count n=items %}…{% plural %}…{% endblocktrans %}` ->
  `erli18n:ngettext/5` (CLDR plural selection on the resolved count)

Because the catalogs are authored in erlydtl's `{{ var }}` placeholder dialect
(not erli18n's `%{var}` `*f` family), they live in a dedicated `web` domain that is
never shared with hand-written erli18n call sites.
""".

-export([run/0]).

%% The compiled template is loaded under a single, stable module atom. `run/0`
%% compiles it ONCE and renders it repeatedly (one render per locale), so there is
%% no reload race — the distinct-module-per-case discipline only matters when
%% compiling many different templates in one VM.
-define(TEMPLATE_MODULE, erli18n_erlydtl_demo_page).

-doc """
Compiles the demo template once and prints it rendered in `pt_BR`, `es`, and `en`.

Build the `translation_fun` once and reuse the value (in a server it would be
built at boot and shared across every request). Returns `ok` after printing.
""".
-spec run() -> ok.
run() ->
    %% (1) Build the translation fun ONCE, bound to the `web` domain, and reuse
    %%     the value across every render.
    TFun = erli18n_erlydtl:translation_fun(web),
    %% (2) Compile the combined template a single time to a stable module.
    {ok, Mod} = erlydtl:compile_template(template(), ?TEMPLATE_MODULE),
    %% (3) Render it in each locale. `en` is unloaded -> source fallback.
    lists:foreach(
        fun(Locale) -> render_locale(Mod, TFun, Locale) end,
        [~"pt_BR", ~"es", ~"en"]
    ),
    ok.

%% One template exercising every bridge mapping. Built from the pinned single-line
%% tag strings joined by newlines (the `web` catalogs key off these exact msgids,
%% and blocktrans keeps the spacing around `{{ var }}`).
-spec template() -> binary().
template() ->
    Trans = ~"{% trans \"Welcome\" %}",
    Ctx = ~"{% trans \"Home\" context \"menu\" %}",
    Block = ~"{% blocktrans %}Hi {{ name }}{% endblocktrans %}",
    Count =
        ~"{% blocktrans count n=items %}{{ n }} message{% plural %}{{ n }} messages{% endblocktrans %}",
    Nl = ~"\n",
    <<Trans/binary, Nl/binary, Ctx/binary, Nl/binary, Block/binary, Nl/binary, Count/binary>>.

%% Render the compiled template in one locale and print it.
%%
%% Two locale styles are available; this uses (a), the recommended, spawn-safe
%% form. erlydtl binds the locale option once per render and hands the same binary
%% to every node, so the fast `is_binary/1` branch of `erli18n_erlydtl` is taken
%% with no per-node process-dictionary read, and it is safe across a spawn:
%%
%%   (a) explicit locale — used below:
%%         Mod:render(Context, [{translation_fun, TFun}, {locale, Locale}])
%%
%%   (b) zero-config — set the per-process locale once (exactly as the
%%       erli18n_cowboy / erli18n_elli middleware does on each request process),
%%       then omit the option so every node reads erli18n:which_locale/0:
%%         ok = erli18n:setlocale(Locale),
%%         Mod:render(Context, [{translation_fun, TFun}])
%%       Safe ONLY when render/2 runs in the same process that called setlocale/1
%%       — per-process locale is not inherited across a spawn, so a pooled/offloaded
%%       render worker starts at which_locale() = undefined and must be passed the
%%       locale explicitly (the (a) form).
render_locale(Mod, TFun, Locale) ->
    %% erlydtl owns interpolation: `name` fills `{{ name }}`, `items` resolves the
    %% blocktrans counter `n` (3 -> plural form).
    Context = [{name, ~"Ada"}, {items, 3}],
    {ok, Html} = Mod:render(Context, [{translation_fun, TFun}, {locale, Locale}]),
    io:format("== locale: ~ts ==~n~ts~n~n", [Locale, Html]),
    ok.
