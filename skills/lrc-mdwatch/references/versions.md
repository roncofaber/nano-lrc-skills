# mdwatch 0.15 and 0.16

0.15 and earlier is the bash collector at `/global/home/groups/nano/share/mdwatch`; its home is `~/.local/state/mdwatch`, with settings, `hooks.d/` and `probes.d/` in `~/.config/mdwatch`.

0.16 is the Python collector (alpha) at `/global/home/groups/nano/share/mdwatch-py`; its home is `~/.mdwatch` (events, journal, `hooks.d/`, `probes/`, `config.toml`), and `config.env` stays in `~/.config/mdwatch` for hooks. It needs `/usr/bin/python3.12`, present on login and compute nodes. Commands, job comment options, `wait` arguments and exit codes are the same.

Move an existing install with `/global/home/groups/nano/share/mdwatch-py/bin/mdwatch migrate` and never run `install` from 0.16 on an account that has 0.15 state. Migrate copies the state, points the timer at 0.16 and makes the 0.15 `mdwatch` on PATH forward every command, so scripts keep calling `mdwatch`. A `mdwatch wait` started by 0.14 or earlier cannot hand over: restart it. `mdwatch migrate --back` returns to 0.15 and keeps all state; jobs that changed under 0.16 are announced again.
