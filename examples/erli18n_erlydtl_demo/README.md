# erli18n_erlydtl_demo

A standalone, runnable example of the optional [`erli18n_erlydtl`](https://hexdocs.pm/erli18n/erli18n_erlydtl.html)
bridge: **translate [erlydtl](https://github.com/erlydtl/erlydtl) template tags
through erli18n's gettext core**.

## What it shows

`erli18n_erlydtl:translation_fun/1` returns a render-time `fun/2` that erlydtl
calls for every `{% trans %}` / `{% blocktrans %}` node. The fun maps each tag to
the matching gettext call and returns the translated string; erlydtl keeps
ownership of `{{ var }}` interpolation and auto-escaping. One template exercises
every mapping:

| erlydtl tag | erli18n call |
| :-- | :-- |
| `{% trans "Welcome" %}` | `erli18n:gettext/3` |
| `{% trans "Home" context "menu" %}` | `erli18n:pgettext/4` |
| `{% blocktrans %}Hi {{ name }}{% endblocktrans %}` | `erli18n:gettext/3` |
| `{% blocktrans count n=items %}…{% plural %}…{% endblocktrans %}` | `erli18n:ngettext/5` |

Two catalogs are loaded at boot — `pt_BR` and `es` — into a dedicated `web`
gettext domain. `en` is the (deliberately unloaded) default locale, so it
demonstrates the **miss -> source fallback**: each tag renders its raw English
msgid, with erlydtl still interpolating `{{ var }}`.

### Why a dedicated `web` domain

The bridge's msgid for a `{% blocktrans %}` **is** the unparsed block source, so
its `{{ var }}` markers are part of the key, and the catalog `msgstr` carries the
same markers verbatim (see `priv/gettext/pt_BR/LC_MESSAGES/web.po`). erlydtl
substitutes and escapes the *value* from the render context. That means these
catalogs are authored in erlydtl's `{{ var }}` placeholder dialect — **not**
erli18n's `%{var}` (`gettextf` / `ngettextf`) dialect. Keeping them in their own
`web` domain avoids ever sharing a msgid with a hand-written erli18n call site.

## First-time setup

The `erli18n_erlydtl` bridge shipped in `erli18n` 0.8.0, so a real app can depend
on `{erli18n, "~> 0.8"}` from Hex. This example instead resolves `erli18n` from
the in-repo source through a gitignored `_checkouts/` symlink, so it always builds
against the umbrella's current HEAD rather than the last Hex release. Create it
once:

```sh
ln -s ../../../apps/erli18n examples/erli18n_erlydtl_demo/_checkouts/erli18n
```

(`erlydtl` resolves from its pinned git tag `0.15.0` — that tag is not on Hex, but
the bridge works with the Hex `erlydtl` 0.14.0 just as well; see `rebar.config`.)

## Run

```sh
cd examples/erli18n_erlydtl_demo
rebar3 shell
```

Then, in the shell:

```erlang
erli18n_erlydtl_demo:run().
```

It compiles the demo template once and prints it rendered in `pt_BR`, `es`, and
`en` (the last showing the source fallback):

```text
== locale: pt_BR ==
Bem-vindo
Início
Olá Ada
3 mensagens

== locale: es ==
Bienvenido
Inicio
Hola Ada
3 mensajes

== locale: en ==
Welcome
Home
Hi Ada
3 messages
```

## Locale: explicit vs. zero-config

`run/0` renders with the **explicit** `{locale, Locale}` option — the recommended,
spawn-safe form. erlydtl binds the locale once per render and hands the same
binary to every node:

```erlang
Mod:render(Context, [{translation_fun, TFun}, {locale, Locale}]).
```

There is also a **zero-config** form: set the per-process locale once (exactly as
the `erli18n_cowboy` / `erli18n_elli` middleware does on each request process),
then omit the option so every node reads `erli18n:which_locale/0`:

```erlang
ok = erli18n:setlocale(Locale),
Mod:render(Context, [{translation_fun, TFun}]).
```

The zero-config form is only safe when `render/2` runs in the **same** process
that called `setlocale/1` — the per-process locale is not inherited across a
`spawn`, so a pooled or offloaded render worker starts at
`erli18n:which_locale() = undefined` and must be passed the locale explicitly. See
`src/erli18n_erlydtl_demo.erl` for both forms side by side, and the
[`erli18n_erlydtl`](https://hexdocs.pm/erli18n/erli18n_erlydtl.html) module docs
for the full tag mapping, count normalization, and miss semantics.
