-module(erli18n_erlydtl_demo_app).

-moduledoc """
Boots the demo application, after loading the template-facing catalogs into the
dedicated `web` gettext domain.

Unlike the Cowboy/Elli adapters, `erli18n_erlydtl` is not a framework seam: it is
a pure `(phrase, locale) -> binary()` fun that an erlydtl render invokes. So this
app has nothing to wire into a request pipeline — it just loads the catalogs and
starts a bare supervisor. The actual bridge demo runs on demand via
`erli18n_erlydtl_demo:run/0`.

The `pt_BR` and `es` catalogs are loaded; `en` is the (deliberately unloaded)
default, so a msgid with no matching catalog falls back to the raw English source
text — which `run/0` renders to show the miss -> source path.
""".

-behaviour(application).

-export([start/2, stop/1]).

start(_StartType, _StartArgs) ->
    ok = load_catalogs(),
    %% `en` is intentionally NOT loaded: it is the default locale, so a msgid
    %% with no matching catalog resolves to the raw (English) source text.
    erli18n:set_default_locale(~"en"),
    erli18n_erlydtl_demo_sup:start_link().

stop(_State) ->
    ok.

%% Load the bundled `pt_BR` + `es` catalogs into the dedicated `web` gettext
%% domain. A failed load crashes the boot on purpose — a broken example should
%% fail loudly rather than silently serve raw msgids.
load_catalogs() ->
    Dir = filename:join(code:priv_dir(erli18n_erlydtl_demo), "gettext"),
    Po = fun(Locale) ->
        filename:join([Dir, Locale, "LC_MESSAGES", "web.po"])
    end,
    {ok, _} = erli18n_server:ensure_loaded(web, ~"pt_BR", Po("pt_BR")),
    {ok, _} = erli18n_server:ensure_loaded(web, ~"es", Po("es")),
    ok.
