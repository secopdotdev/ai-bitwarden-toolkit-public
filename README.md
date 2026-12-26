# ai-bitwarden-toolkit

Let an AI coding agent use credentials from your Bitwarden vault without printing them into its session.

It is for people who run Claude Code, or any other agent that runs shell commands, and who keep their secrets in Bitwarden. The agent asks for a credential by entry name. A small `bw-*` script fetches it from the vault and delivers it straight to where it is needed: a git-ignored `.env` file, one command's environment, a login form in Chrome, an ssh-agent or a file.

**It runs on WSL2 (Linux on Windows) only.** Enrolment encrypts your vault keys with Windows DPAPI, approving a repository needs a click in a Windows dialog, the Chrome scripts drive a Chrome running on Windows, and the auto-lock is a systemd user timer inside WSL.

It prevents accidents and reduces what a prompt-injected agent gets by accident. It is **not** a boundary against a hostile process running as your user. Read [How credentials stay out of the AI session's context](#how-credentials-stay-out-of-the-ai-sessions-context) and [Known limits](#known-limits) before you rely on it.

## The model in four lines

- **You enrol once** (`bw-enroll`): the vault keys are stored encrypted for your Windows login.
- **You approve each repository** (`bw-approve`) the agent may work in.
- **You choose the entries**: of your vault, only those in the folder `claude` (or below), with master-password re-prompt off, can be used. Secrets Manager (`bws://`) secrets have no such check: they are limited only by what the access token can read, so give it a narrow token.
- **The agent does the rest**: it unlocks on demand, the session expires (default 8h), and `bw-lock` ends it early.

## Problems it solves

The entry names, hosts and values below are made up.

### The agent needs an API key in `.env`

Without help the agent reads the key, or asks you to paste it into the chat. Instead:

```
bw-env-set GH_TOKEN github --create        # writes GH_TOKEN='...' into the ignored .env
bw-env-set DB_PASSWORD bw://acme-db/password --file .env.local --create
```

`bw-env-set` needs the `ai-dotenv-cli-toolkit` project checked out beside this folder (see [Install](#install)).

The command prints the variable name and the file, not the value. The target must be git-ignored, untracked, not a symlink and inside the approved repository (never in a nested repository, never outside it; a symlinked parent is resolved first and must lead into the approved repository). A name that starts with `:` is taken as a plain file name, not as git pathspec magic. Anything else is refused with exit 5. An empty value, one holding a single quote, a backslash, `${`, a line break or another non-printable character, or one over 4096 characters is refused, because it cannot be written safely as one `KEY='value'` line.

Do not read, `cat`, `grep` or `diff` the files that `bw-env-set` and `bw-file` write: they hold the real secret. To see which keys a file has, use `env-toolkit report .env` from [ai-dotenv-cli-toolkit](#install).

### A command needs a token, but not on its command line

```
bw-run -e GH_TOKEN=bw://github/password -- gh pr list
bw-run --stdin bw://registry/password -- docker login registry.example.com -u ci --password-stdin
```

The value goes into the environment (or standard input) of that one command. It is not in the argument list and not in the agent's shell. Echoes of the value in the command's output are masked on a best-effort basis (see the limits).

### A web login, without the agent seeing the password or TOTP

```
bw-fill-chrome portal --field '#login=username' --field '#pw=password' --totp '#otp' --submit 'button[type=submit]'
bw-capture-chrome '#new-token' portal API_TOKEN      # store a token the page shows
```

The page must already be open in an automation Chrome (see [Automation Chrome](#automation-chrome)) and its origin must be one of the entry's sites, otherwise exit 5 and nothing is typed. Do not screenshot or snapshot the page afterwards.

### An SSH key

```
bw-ssh-add deploy-key --ttl 1h
SSH_AUTH_SOCK=<path it printed> ssh deploy@server.example.com
```

The key goes into a dedicated, time-limited ssh-agent, not into a file.

### A secret file or attachment (certificate, kubeconfig, service-account JSON)

```
bw-file kube notes --out ./out/kubeconfig
bw-file kube attachment:ca.pem --out ./out/ca.pem
bw-attach kube ./out/new-cert.pem          # upload a file to an entry
```

The same target rules as `bw-env-set` apply, and the file is owner-only.

### Finding the right entry without seeing values

```
bw-suggest                                  # entries that probably belong to this repository
bw-find --format lines github               # id, name, username, type, sites, folder, usable
bw-find --url acme.example.test:8443 --user svc
```

Both print metadata only: never notes, passwords, TOTP secrets, field values or URL paths. They search the whole vault (not the trash) and mark each entry `usable` or not, so you can see what to move into folder `claude`. `bw-suggest` takes its hints from git remote hosts and from variable names in example env files, never from `.env`, and can also use a project map you maintain (copy `lib/bw-suggest-map.example.tsv`, which holds made-up rows, to `lib/bw-suggest-map.tsv` and replace them; git ignores your copy). Details: [docs/AGENT-SEARCH.md](docs/AGENT-SEARCH.md).

### Storing or rotating a secret

```
bw-create 'OPNsense firewall | prod | read-only' --url https://fw.example.com --generate
bw-set 'OPNsense firewall | prod | read-only' password --generate --keep-previous
some-cli token create | jq -r .token | bw-set acme api-token --stdin
```

A new secret can be generated or piped in; the scripts do not print it.

### Delete, rename, restore

```
bw-delete old-svc                           # to the Bitwarden trash (kept 30 days)
bw-restore 11111111-2222-3333-4444-555555555555
bw-rename old-svc 'Acme API | prod | read-only'    # only the name changes
```

There is no permanent delete of an entry. Deleting one attachment (`--attachment ID`) is permanent.

### Limiting which repositories and which entries

```
cd your-repo && bw-approve                  # you, in a terminal, then Yes in the Windows dialog
bw-approve list
bw-approve revoke
```

An unapproved repository gets exit 5. So does an entry outside folder `claude`, or one with re-prompt on. The folder name is fixed (`BITWARD_FOLDER` is ignored).

### Locking

```
bw-status                                   # vault state; prints no values
bw-lock                                     # lock now, clear the cached key, stop the ssh-agent
```

The session key lives in the kernel keyring and expires (default 8h, `BITWARD_TTL`). At expiry a systemd user service runs `bw-lock`.

## How credentials stay out of the AI session's context

Mechanisms:

- The scripts hand values on through pipes and environment variables, not command-line arguments, and do not print them.
- `bw` and `bws` get an allow-listed environment, so no `BW_*`, proxy or Node variable can redirect the master password, API key or access token. A planted `bw` or `bws` on `PATH` still could (see Known limits).
- Values are delivered to their destination: an ignored file, one command's environment or stdin, a page field, an ssh-agent. The success messages name the key, entry id or path.
- `bw-run` masks echoes of the values it passed to the command (best-effort).
- Chrome fill refuses a page whose origin does not match the entry, and checks the origin atomically with each action.
- Search and suggest commands return metadata only.
- Refusals are clear exit codes, and the agent guide tells the agent to stop rather than look for another way.

What the agent **does** see: entry names, usernames, entry ids, sites (`scheme://host[:port]`), folder names, custom field names, entry types, attachment names and sizes, whether an entry has a password, TOTP or notes, its creation and revision dates and, with `bw-find --scan-notes`, the ids of the gitleaks rules that matched in a note. If any of that is sensitive for you, do not give the agent these commands.

What can still leak:

- **Anything the agent can run, it can misuse.** An agent with a shell can read the `.env` file `bw-env-set` just wrote, print its own environment inside `bw-run`, or call `bw` or `keyctl` itself. The guide tells it not to; nothing here stops it.
- **The enrolled keys are decryptable by your user.** Windows DPAPI protects them from other Windows users and other machines, not from a process running as you, which can make the same `powershell.exe` call the toolkit makes.
- **The automation Chrome is remote controlled.** Anything that can reach its debugging port can read the page, including a value just typed into it.
- **`bw-run` masking has gaps** (below), and a command can send what it was given anywhere.

If your agent supports deny rules, deny `bw`, `keyctl`, `powershell.exe` and reads of `~/.config/bitward` there. That narrows accidents further; it is still not a sandbox.

## Requirements

- WSL2 with systemd (a working systemd user manager) and Windows interop (`powershell.exe`).
- `bw` (the Bitwarden CLI, logged in once per machine), `jq`, `keyctl` (keyutils), `flock`, `git`, `ssh-agent` and `ssh-add`.
- `python3` 3.10 or newer, standard library only; every Python helper runs as `python3 -I -B`.
- For `bw-env-set`: a checkout of `ai-dotenv-cli-toolkit` next to this one (see Install). That project declares Python 3.11 or newer for itself.
- For the Chrome scripts: `curl`, `/usr/bin/wslinfo`, `/usr/sbin/ip`, WSL networking in mirrored or NAT mode, and an automation Chrome. `websockets` 16.0 is vendored under `lib/vendor/`, so no pip install is needed.
- Optional: `bws` for Bitwarden Secrets Manager; `gitleaks` 8.30 or newer for `bw-find --scan-notes`.

## Install

**`bw-env-set` needs the `ai-dotenv-cli-toolkit` project checked out beside this folder**, as `../ai-dotenv-cli-toolkit`. Without it `bw-env-set` exits 5 and writes nothing; the other scripts do not use it. The sibling is published as `ai-dotenv-cli-toolkit-public`; keep the folder argument `ai-dotenv-cli-toolkit` in the commands below, because the helper looks for that name.

The two projects must sit side by side, with these directory names:

```
git clone https://github.com/secopdotdev/ai-bitwarden-toolkit-public.git ai-bitwarden-toolkit
git clone https://github.com/secopdotdev/ai-dotenv-cli-toolkit-public.git ai-dotenv-cli-toolkit
chmod -R go-w ai-bitwarden-toolkit ai-dotenv-cli-toolkit
export PATH="$PWD/ai-bitwarden-toolkit/bin:$PATH"     # add the same line to your shell profile
```

`bw-env-set` loads one module of the sibling, `ai-dotenv-cli-toolkit/src/env_toolkit/core.py`, and only if that tree is owned by you and not group- or world-writable (`chmod -R go-w <dir>`); otherwise it exits 5 and names the path. No environment variable changes where it is loaded from. Install the `env-toolkit` command as that project's README describes if you want `env-toolkit report`.

`XDG_RUNTIME_DIR` must be a real directory owned by you with no group or other write bit (the usual `/run/user/UID`, mode 700); the toolkit refuses to run (exit 2) with a shared one. The configuration directory is `~/.config/bitward/` (the scripts use the short name `bitward`). It must be a real directory you own, not a symlink: one made by a dotfile manager is refused with exit 2. The same applies to `XDG_RUNTIME_DIR`, with or without a trailing slash.

A failed `bw` or DPAPI call leaves one line in `~/.local/state/bitward/failures.log` (mode 600, kept under 64 KiB): time, tool, verb, exit code, seconds and a class, never arguments or error text.

## One-time setup (you, in an interactive terminal)

1. `bw-enroll` asks for the vault master password, the API key (client id and secret) and optionally a Secrets Manager access token. They are encrypted with Windows DPAPI (this Windows login only) and stored under `~/.config/bitward/keys/` (mode 600). Keys that are already enrolled are reused, not asked for again: a plain re-run checks which of `master`, `clientid`, `clientsecret` (required) and `bws` (optional) exist, asks only for the missing ones (an empty answer skips the Secrets Manager token), and when nothing is missing prints the enrolled names and exits 0 without a dialog or any file change. Ambient `BW_*` / `BWS_*` variables and dotenv files are never read as values. To change a key that exists, name it: `bw-enroll --replace NAME [NAME...]` (NAME is `master`, `clientid`, `clientsecret` or `bws`; an unknown, repeated or not-yet-enrolled name is exit 2). That form asks for a Yes click in a Windows dialog first (a terminal alone is not proof of a person, since an agent can allocate a pty), asks only for the named values, and keeps the old keys unless every new value was stored. If `bw` is not logged in yet, run `bw-login` once (terminal only; it uses the enrolled API key).
2. In each repository the agent may use: `cd repo && bw-approve` (a Windows dialog asks you to confirm). Approvals live in `~/.config/bitward/approved-repos`, outside any repository. `bw-approve revoke` removes one exact line (a directory with no line of its own exits 6 and names the covering parent line). `bw-approve list` shows all lines and marks the current directory `(current)`, the line that covers it `(covers current)`, a line with no `.git` `(plain: covers all below)`, a missing directory `(missing)` and a line that never covers (`$HOME`, an ancestor of it, empty or relative, or not the physical spelling) `(never covers)`; a line with control characters is shown escaped. An approval covers the approved directory and everything below it (subdirectories, nested repositories, submodules, worktrees inside it); a plain directory can be approved, so approving `~/dev` covers every repository under it. `/`, `$HOME` and any ancestor of `$HOME` are refused. Do not approve a shared or very broad directory such as `/tmp` or `/mnt`: nothing refuses it, and everything below it would be covered.
3. Put the credentials the agent may use in the vault folder `claude`.
4. Optional: `export BITWARD_TTL=4h` to change the session lifetime. `BITWARD_TTL` and `--ttl` are inputs of the caller, accepted from 1m to 7d; the 8h is a default, not a cap, and a process running as you can ask for 7d. At expiry the vault is locked and the cached session cleared; the next request from an approved repository unlocks again. The expiry job runs `bw-lock --quiet` in `/` with the cleaned PATH of the unlock that armed it, and the keyring key also has its own timeout. A new unlock stops a previous expiry job that is still running.

If the Windows login session is unavailable, the scripts exit 3 ("locked") and never prompt the agent. Each DPAPI call to `powershell.exe` has a 60 s time limit; one that hangs counts as a DPAPI failure (an unlock exits 3).

## Tell your agent

Add something like this to your agent instructions (`CLAUDE.md`, `AGENTS.md` or the equivalent):

```
## Credentials
Credentials come from the bw-* commands. Run `bw-help` first and follow it.
Never run bw, keyctl, env or printenv to look for credentials. Never read ~/.config/bitward
or a file written by bw-env-set or bw-file. On exit code 3, 4 or 5 stop and tell me.
```

`bw-help` prints [AGENT-GUIDE.md](AGENT-GUIDE.md), `bw-help --list` lists the commands and `bw-help bw-NAME` shows one command's help. Let the agent run `bw-help` when it needs the guide instead of importing the file into every session.

The rules in the guide:

- Use only the `bw-*` scripts. Never run `bw get`, `bw list`, `bw unlock`, `keyctl pipe`, `env` or `printenv` to look at credentials.
- Never ask for, print, log, paste or commit a secret value. Pass references (`bw://ITEM/FIELD`, `bws://UUID`) or entry names.
- Do not edit `.mcp.json` or any committed file with values.
- On exit 3, 4 or 5 stop and report. Do not look for a way around it.

## Automation Chrome

`bw-fill-chrome` and `bw-capture-chrome` connect to a Chrome that you start yourself with remote debugging on, using a separate profile directory so it is not your everyday browser. For example, in Windows PowerShell:

```
& "$env:ProgramFiles\Google\Chrome\Application\chrome.exe" --remote-debugging-port=19222 --user-data-dir="$env:LOCALAPPDATA\automation-chrome"
```

The toolkit never starts or stops Chrome. It finds the Windows host with `lib/resolve-windows-host` (no environment variable changes where that resolver is):

- **WSL mirrored networking** (`wslinfo --networking-mode` prints `mirrored`): it uses `127.0.0.1`.
- **WSL NAT networking** (`nat`, the WSL default): it uses the IPv4 gateway of the default route, which is the Windows host.
- **Any other mode** (`bridged`, `virtioproxy`, `none`): the resolver exits non-zero and nothing is sent, because the default gateway need not be the Windows host.

In NAT mode Chrome is expected to listen for this port on the Windows loopback address only, so that WSL cannot reach it until you forward the port on Windows yourself (for example with `netsh interface portproxy`) and allow it in the firewall. That setup is not part of this toolkit, and neither it nor this Chrome behaviour was tested here. A forwarded debugging port gives full control of that browser to anything that can reach it: restrict it to the WSL address range, or use mirrored mode.

The port is `BITWARD_CDP_PORT` (default 19222; 1024..65535, never 9222, the usual port of a real-profile Chrome). The resolved host must be `localhost` or a loopback or private IPv4 address, otherwise nothing is sent.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | ok |
| 2 | usage, no terminal, or bad environment |
| 3 | vault locked (you must fix it) |
| 4 | not logged in |
| 5 | refused by policy |
| 6 | not found or ambiguous |
| 70 | internal error |
| 125 | `bw-run` only: the command never started |

No script exits with 1 or 139: an unexpected failure (a crashing helper, a failing `rm` or `mktemp`, junk from `jq`) is 70 (for `bw-run`, 125 with `(before run; code 70)`). `bw-run` reports every pre-run failure as 125, with the cause class in the stderr suffix `(before run; code N)`, where N is 2, 3, 4, 5, 6 or 70 (2 = usage or bad environment, 70 = internal or command not found). Treat N = 3, 4 or 5 as the stop rule. A command's own exit 125 cannot be told apart by the code alone; only the suffix marks a pre-run failure. A closed or full stdout after an action that already happened (vault write, lock, approval, the click in `bw-fill-chrome`) does not change the exit code, so no retry is needed because of it. With `HOME` unset or empty every script exits 2 (`bw-run`: 125 with `(before run; code 2)`).

## Known limits

- **An approval covers everything below the approved directory.** Not covered: a worktree outside every approved directory, a sibling whose name only starts like an approved one (`~/dev/app2` for `~/dev/app`), and a path reached through a symlink that leads outside (the physical path counts). A repository cloned or vendored under an approved directory inherits the approval (accepted residual risk). `bw-approve revoke` removes only the named line; a nested line approved on its own stays, and a subtree cannot be excluded from a parent approval. `bw-approve add` does not refuse shared or very broad directories other than `/`, `$HOME` and its ancestors. File writes stay confined to the repository you are in, not the approved parent. Known edge: an ancestor directory holding a `.git` (a dotfiles repository at `$HOME`) captures the non-repository directories below it.
- **Approval is a confirmation against accidents, not a lock.** `bw-approve add` and `revoke` (and `bw-enroll --replace`; a plain `bw-enroll` only adds what is missing) need a terminal and a Yes click in a Windows confirmation dialog (fixed `powershell.exe` and `wslpath` paths, 120 s timeout, default No). An agent in WSL can allocate a pty but cannot click the dialog. An agent that can drive the Windows UI (a Windows browser-automation tool, or `SendKeys` through `powershell.exe`, which was not tested) could; keep such tools away from it. `~/.config/bitward/approved-repos` is an ordinary file of your user: any process running as you can append to it without a dialog. The dialog stops the toolkit's own scripts, nothing more.
- **The importer location is fixed.** `bw-env-set` loads only the line splitter of `ai-dotenv-cli-toolkit/src/env_toolkit/core.py`, from the checkout next to this one. The tree (the `src` directory, `env_toolkit/` and everything in it) must be owned by you and not group- or world-writable. Parent directories are not checked. Whoever can write that sibling checkout runs code with your secret in memory. The configuration and keys are found through `$HOME`; a caller that overrides `HOME` can point at its own, so this prevents accidents, not a deliberate agent.
- **`bw-env-set` edits `KEY=value` lines.** A quoted value that spans lines is replaced as a whole, unless it holds lines that look like other assignments (a stray quote): then nothing is written and it exits 5. An unquoted value that continues on further lines (a bare PEM block, for example) is not recognised as one value: only its first line is replaced.
- **Secrets Manager references are limited only by what the access token can read; give it a narrow token.** A `bws://UUID` reference has no folder or re-prompt check, so every secret the enrolled token can read is usable from every approved repository.
- **`bw-run` masking is best-effort.** It hides accidental echoes of values of 4 bytes or more (shorter ones are not masked): the exact value, each of its lines, its single-line base64 (`base64 -w0`, of the value alone or with the newline `echo` adds), URL-encoded and JSON-escaped forms, per output line. It also masks each line of base64 wrapped at 76 columns, the default of the `base64` command. It does not catch base64 wrapped at another width (`base64 -w64`, PEM style), base64 of the value joined to other text (such as the `user:secret` form of HTTP Basic authentication that a verbose HTTP client prints), shell-quoted or `repr()` forms, hex, a value split over two lines or across `fold`, or a write straight to `bw-run`'s own output descriptor. It is not a boundary: a command can still send away what it was given.
- **`bw-run` strips some ambient variables, even without `--clean-env`.** It removes `SHELLOPTS`, `BASHOPTS`, `BASH_ENV` and `ENV` and every name starting with `BW_`, `BWS_`, `BITWARD` or `BWC_` from the command's environment; a variable you pass with `-e NAME=...` is still set.
- **Chrome fill and capture act on a pinned document.** They read the page's top frame from the browser (`Page.getFrameTree`), refuse unless its origin is one of the entry's, and create an isolated world in that frame. Every check and every action (set a field, click submit, read the captured value) is one page task in that world that first requires `window.top === window` and `location.origin` to equal the pinned origin, so a navigation cannot slip between the check and the action; the capture checks it before and after reading the value, and the frame id, loader id and origin are re-read before the submit click and after the read. A page that changed gives exit 5 ("page changed during fill"); "filled N fields on ORIGIN" is printed only after every task succeeded in the pinned document. Values are assigned with the native setter plus `input`/`change` events, never `Input.insertText` (which goes wherever keyboard focus is) and never key events, so a site that only reacts to real key presses may not accept the fill. A refusal after field N means N fields were set in the verified document and the message says how many (the submit was not clicked). The endpoint must be plain `http://` to `localhost` or a loopback or private IPv4 literal with a port; redirects are not followed. The endpoint is not authenticated.
- **What has not been verified.** The shipped tests run against stand-ins (see Tests): no real vault, no real Chrome and no click in a real Windows dialog. In particular they do not show: the dialog's No click, any `bws://` path against a real `bws`, the native-setter fill on React or Vue forms and split TOTP boxes, same-document (single-page app) navigation, or a NAT-mode Chrome setup. This published copy itself has only been run against the stand-ins, not against a real vault or browser.
- **`bw-enroll` reuses enrolled keys by presence, not by content.** A plain `bw-enroll` treats a non-empty `NAME.dpapi` as enrolled and does not decrypt it; a key that no longer decrypts (another Windows login, a damaged file) is kept until you replace it with `bw-enroll --replace NAME`. Ambient `BW_*` / `BWS_*` variables never count as enrolled values (they are ignored with a warning).
- **`bw-lock` ends the ssh-agent.** `bw-lock` (and the auto-lock) removes the keys from the toolkit's ssh-agent, stops it and deletes its socket; a later `bw-ssh-add` starts a fresh one.
- **PATH is sanitised, not trusted.** On start the scripts drop PATH entries that are relative, empty, inside the working repository (the directory holding the nearest `.git` above the current directory; outside any repository only an entry equal to the current directory is dropped, never its subtree and never when that is `$HOME`, because `bw` often lives under `$HOME`), or writable by group or others (a Windows `/mnt/*` entry is dropped silently), and warn with `ignoring unsafe PATH entries` (no names). A planted tool in an absolute directory you or the agent own with mode 755 outside the repository is still found, and `bash`, `dirname` and `readlink` on the scripts' first lines are looked up through the caller's PATH before the cleaning runs. `powershell.exe` and `wslpath` are never looked up through PATH (the sandbox hook `BITWARD_INSTANCE`, used by the tests, makes a PATH `powershell.exe` win).
- **`bw` and `bws` get an allow-listed environment.** They receive only (as environment, never in their argument lists, so `ps` shows no secret) `PATH`, `HOME`, `USER`, `LOGNAME`, `LANG`, `LC_ALL`, `LC_CTYPE`, `TERM`, `TMPDIR`, `XDG_RUNTIME_DIR` and the per-call secrets; `BITWARDENCLI_*`, `NODE_*`, `*_PROXY`, `SSL_CERT_*`, `BW_*`, `BWS_*`, `LD_*` and `XDG_CONFIG_HOME` are not passed. The price: a proxy or a private CA for `bw`, and a `bw` data directory chosen through `XDG_CONFIG_HOME` or `BITWARDENCLI_APPDATA_DIR`, do not work through these scripts. Entries whose names are not shell identifiers (`A-B=1`, exported bash functions) and bash's own `SHELLOPTS`/`BASHOPTS` are removed by name with `env --unset=NAME`; only such names, never a value, appear in that `env` process's arguments. `bw` calls are time-limited (120 s; 300 s for `bw-status --sync`, 900 s for attachments) and `bws` calls to 30 s.
- **`bash bin/x` is restarted privileged.** Starting a script as `bash bin/x` (instead of running it) would honour `SHELLOPTS`, `POSIXLY_CORRECT`, `FUNCNEST` and exported functions; the library re-executes the script with `bash -p` and clears them. This does not hold against a caller that exports shell functions named like builtins (`exec`, `exit`, `builtin`, `command`, `unset`): bash imports them before the guard runs. Only a deliberate caller does that.
- **Existence of an entry outside the folder can be probed.** `bw-run`, `bw-env-set`, `bw-file` and the other readers answer exit 5 for an existing entry outside `claude` and exit 6 for one that does not exist, and `bw-create` refuses a name that exists anywhere in the vault: an agent can learn by name which service names exist. Never values. Kept on purpose (5 tells the agent to stop). `bw-find` also lists entries outside `claude` by design.
- **Archived entries and name collisions.** `bw-create` and `bw-rename` also check archived entries for the new name, but the `bw` CLI (seen with 2026.9.0) lists them only on an account with Premium. Without Premium an archived entry is invisible to the check, and unarchiving it can leave two entries with one name (lookups then exit 6).
- **`bw-run` after the command started.** Once `bw-run` has replaced itself with its Python helper, a crash of that helper (an interpreter fault) is reported with the crash's own status, not 125. The 3.10 interpreter check happens before. A backgrounded grandchild that keeps `bw-run`'s output open keeps `bw-run` waiting.
- **Git's ignore decision uses the repository only.** The global and system git config, `XDG_CONFIG_HOME`, `core.excludesFile` and `~/.config/git/ignore` are disabled when `bw-env-set` and `bw-file` ask git whether a target is ignored, so only the repository's `.gitignore` files and `.git/info/exclude` count (a path ignored only by your global ignore file is refused). The agent can still edit those repository files to make a path ignored; that is not more than it can already do in the repository.
- **Plaintext attachments and the kill signal.** `bw-file attachment:` stages the attachment in the runtime directory and removes it on exit; after a `SIGKILL` it stays until the next `bw-lock`, the expiry job, or the next `bw-file` that finds it older than 30 minutes.

## Layout

`bin/` the `bw-*` scripts; `lib/bw-common.sh` and `lib/bw_common.py` shared helpers; `lib/dpapi.sh` the DPAPI store; `lib/resolve-windows-host`; `lib/bw_run.py`, `lib/bw_cdp.py`, `lib/bw_find.py`, `lib/bw_suggest.py` helpers; `lib/vendor/` vendored `websockets`; `docs/` the [command index](docs/INDEX.md), [user guide](docs/USER-GUIDE.md) and [search playbook](docs/AGENT-SEARCH.md); `tests/` smoke checks.

## Tests

`bash tests/smoke-8.sh` checks the deliverables and runs the other smokes; it takes well over five minutes and needs the sibling checkout described under [Install](#install). The shipped tests run against stand-ins: a fake `bw` and `bws`, a fake Chrome debugging endpoint and dummy values in a scratch home directory, with no network. They are not hermetic: they use your Windows `powershell.exe` for DPAPI, the kernel keyring, a real ssh-agent and a systemd user manager. See [tests/README.md](tests/README.md).

## Licence

MIT, see [LICENSE](LICENSE). The vendored `websockets` library is BSD-3-Clause, see [lib/vendor/websockets-LICENSE](lib/vendor/websockets-LICENSE). One of its files, `websockets/asyncio/async_timeout.py`, is Apache-2.0 ([text](lib/vendor/Apache-2.0-LICENSE)) with a part under PSF-2.0 ([text](lib/vendor/PSF-2.0-LICENSE)).
