-module(erli18n_erlydtl_demo_sup).

-moduledoc """
Minimal top-level supervisor. The bridge demo is a pure render path with no
long-running processes of its own, so this supervisor carries no children — it
exists only to satisfy the `application` behaviour's `start/2 -> {ok, Pid}`
contract.
""".

-behaviour(supervisor).

-export([start_link/0, init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    {ok, {#{strategy => one_for_one, intensity => 1, period => 5}, []}}.
