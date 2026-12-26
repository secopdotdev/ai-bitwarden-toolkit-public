# ai-bitwarden-toolkit index: use-case to script

Every use-case below is one script command. Scripts print ids, paths, names, usernames and fixed messages, never passwords, TOTP codes, notes or field values.
Every script prints its docstring (the `#:` header lines of the file: purpose, usage, exit codes) and exits 0 for `--help` or `-h` as the FIRST argument; this is handled before anything else loads and never touches the vault.
Exit codes: 0 ok; 2 usage or no terminal; 3 locked; 4 unauthenticated; 5 refused by policy; 6 not found or ambiguous; 70 internal.
`bw-run` returns 125 before the command starts and the command's own code after (128+N if killed by signal N). `bw-status` reports state and exits 0 whatever the state (except `--sync`, which can exit 3, 4, 5 or 70, and a broken runtime directory). No script exits with 1 or 139: an unexpected failure is 70 (for `bw-run`, 125 with `(before run; code 70)`). A closed or full stdout after an action that already happened (a vault write, lock, approval, a Chrome fill and submit) does not change the exit code. With `HOME` unset or empty every script exits 2 (`bw-help` needs no HOME and exits 0; `bw-run`: 125, `(before run; code 2)`).
`bw-run` reports every pre-run failure as 125. The cause class is in the stderr suffix `(before run; code N)`, where N is 2, 3, 4, 5, 6 or 70 (2 = usage or bad environment, 70 = internal or command not found). Treat N = 3, 4 or 5 as the stop rule. A command's own exit 125 is indistinguishable from the exit code alone; only a `(before run; code N)` suffix on stderr marks a pre-run failure.

References: `bw://ITEM[/FIELD]` (ITEM = exact name or UUID, FIELD = `password` (default), `username`, `totp`, `notes`, `uri`, `ssh-key`, or a custom field name; `field:NAME` forces a custom field) and `bws://SECRET-UUID` (Secrets Manager).
Of the vault, only entries in the folder `claude` (fixed; `BITWARD_FOLDER` is ignored) are released. `bws://` secrets have no folder check: they are limited only by what the access token can read.

## Scripts

| Script | Use-case | Example |
|---|---|---|
| `bw-enroll` | One-time operator setup of stored keys (terminal only). Keys already enrolled (`master`, `clientid`, `clientsecret`, `bws`) are reused: a plain run asks only for the missing ones and exits 0 with no dialog and no file change when nothing is missing. Replacing one needs `--replace NAME [NAME...]` and a Yes click in the Windows dialog; unknown, repeated or not-enrolled names are exit 2. Ambient `BW_*`/`BWS_*` variables are never values | `bw-enroll` or `bw-enroll --replace master` |
| `bw-approve` | Approve / revoke / list repos (add/revoke need a terminal and a Yes click in a Windows dialog); `bw-approve add\|revoke [DIR]` names another directory; an approval covers that directory and everything below it (`/`, `$HOME` and its ancestors refused; revoke removes only the exact line, exit 6 when the directory has none and a parent line covers it; list marks `(current)`, `(covers current)`, `(plain: covers all below)`, `(missing)`, `(never covers)`) | `bw-approve` , `bw-approve revoke` , `bw-approve add ~/work/svc` , `bw-approve list` |
| `bw-login` | Log the machine in to the vault (terminal only) | `bw-login` |
| `bw-unlock` | Unlock for `BITWARD_TTL` (default 8h, a caller input between 1m and 7d, not a cap); auto from enrolled keys, or `--interactive` | `bw-unlock --ttl 4h` |
| `bw-help` | Print the agent guide `AGENT-GUIDE.md`; `--list` the commands; `bw-NAME` that command's help (no vault) | `bw-help --list` |
| `bw-lock` | Lock, clear the cached session and stop the `bw-ssh-add` agent | `bw-lock` |
| `bw-status` | State, last sync, lifetime left, repo approval (`approved (via <parent>)` when a parent directory covers it); optional sync | `bw-status --sync` |
| `bw-find` | Search entries by name, username, URL host/port/path prefix, custom field name and type; check which fields exist (metadata only) | `bw-find github --url github.com`, `bw-find acme prod`, `bw-find --format lines --url example.test:8443` |
| `bw-suggest` | Suggest entries for the approved repository from non-secret hints (hosts from `.git/config` remotes and variable names, `*.example`/`*.sample`/`*.template` env files; never `.env`; no `git` run); map rows also match every directory above the repo up to the outermost covering approved directory (a worktree gets its parent repo's rows when the parent or a directory above it is approved, or the worktree has its own line next to the parent's); output marked untrusted | `bw-suggest` , `bw-suggest --format json` |
| `bw-env-set` | **Primary**: set one variable in the real local env file | `bw-env-set API_KEY dummy-api` |
| `bw-run` | Run a command with secrets in its environment | `bw-run -e TOK=bw://svc/password -- ./test.sh` |
| `bw-fill-chrome` | Fill login forms (incl. one-time code) in Windows Chrome; the page must already be open in the automation Chrome. Each field is checked and set in one page task pinned to the verified document; a page that changed gives exit 5 (earlier fields of that run may already be set) | `bw-fill-chrome svc --field '#user=username' --field '#pw=password' --totp '#otp' --submit '#go'` |
| `bw-capture-chrome` | Store a token shown on a page into the vault; the page must already be open in the automation Chrome; a page that changed during the read gives exit 5 and nothing is stored | `bw-capture-chrome '#token' svc api-token` |
| `bw-file` | Write a field, note or attachment to an owner-only file | `bw-file kube notes --out ./out/kubeconfig` |
| `bw-ssh-add` | Load an SSH key into a dedicated, time-limited agent | `bw-ssh-add deploy-key --ttl 1h` |
| `bw-create` | Create an entry (optionally generated password) | `bw-create svc --url https://svc.example --username bob --generate` |
| `bw-set` | Set or rotate one field | `bw-set svc password --generate --keep-previous` |
| `bw-attach` | Upload an attachment | `bw-attach svc ./cert.pem` |
| `bw-delete` | Move an entry to the trash (30 days; there is no permanent delete) or delete one attachment (permanent) | `bw-delete old-svc` |
| `bw-rename` | Rename ONE entry (only the name changes; refused while a live entry has that name); undo by renaming back | `bw-rename old-svc 'Acme API \| prod \| read-only'` |
| `bw-restore` | Bring an entry back from the trash by UUID; refused while a live entry has the same name | `bw-restore 11111111-2222-3333-4444-555555555555` |

`bw-env-set` and `bw-file` write the real secret to disk: the target must be git-ignored, untracked, not a symlink, not on a Windows mount (`/mnt/c`...) and in an existing directory (otherwise exit 5). It must also resolve inside the approved repository, outside any nested repository, and be writable; an existing file must not be read-only or executable; no trailing `/` or control characters in the path. The git checks take the file name as a plain path (a name starting with `:` is not read as pathspec magic). Any write error (unwritable directory, over-long name, quota) is exit 5, not 70; `--dry` checks writability, so the refusal happens before the vault is opened. `bw-env-set` needs `--create` for a file that does not exist yet; `bw-file` needs `--force` to replace one.

## Options beyond the examples

- `bw-run`: `-e NAME=REF` (repeatable), `--stdin REF` (feeds the value to the command's standard input), `--clean-env`, `--no-mask`.
- `bw-fill-chrome` and `bw-capture-chrome`: `--target URL-SUBSTRING` picks the Chrome tab by URL substring. `bw-fill-chrome` FIELD must match `[A-Za-z0-9_:. -]+`. You start the automation Chrome yourself (see [README](../README.md#automation-chrome)); the toolkit finds the Windows host with `lib/resolve-windows-host` (`127.0.0.1` in WSL mirrored networking, the default-route gateway in NAT mode, and it fails in any other mode; no environment variable changes where the resolver is). The host must be `localhost` or a loopback/private IPv4 literal, the CDP endpoint is plain `http://` to it with no redirects, and `BITWARD_CDP_PORT` is 1024..65535 and not 9222.
- `bw-create`: `--folder F` (must be `claude` or below), `--generate[=LEN]` (8..128, default 32), `--password-stdin`, `--note-stdin`.
- `bw-set`: `--generate[=LEN]`, `--stdin` (one trailing newline dropped), `--from-file PATH`, `--keep-previous`; exactly one of the three input modes, and a non-empty field name. `bw-set` and `bw-capture-chrome` cannot set `uri` or `ssh-key` (exit 2).
- `bw-find [TERMS...]`: every term must hit one of name, username, URL host, folder name, custom field names, item type (AND; case, accents and `- _ . space` ignored); `--any` makes it OR, ranked. `--user S`, `--url U` (`[scheme://]host[:port][/path]`: host equal or dot-suffix, port equal to the effective port, path prefix on a segment boundary; query/fragment ignored), `--field NAME` (presence only), `--type login|note|card|identity|ssh|bank|license|passport`, `--limit N`, `--format lines|json|ids` (`lines`: one TAB-separated line per entry, id name username type sites folder usable; the compact form for agents), `--scan-notes` (opt-in, json only: adds `notes_secret_rules`, gitleaks rule ids found in the notes, one batched gitleaks run; misses prose passwords), `--folder NAME` (any folder: that folder and below). Scope is the whole vault, not trashed (entries with no folder and re-prompt entries included); it is applied first. Every record says whether it is usable (`usable` true only in folder `claude` or below with re-prompt off; the secret-use commands still refuse the rest, exit 5), and json adds `attachments` (`[{id,name,size}]`; `size` is the stored, encrypted size in bytes, larger than the file; `id` feeds `bw-delete ITEM --attachment ID`), `reprompt`, `creation_date`, `revision_date`, `password_revision_date`. Never searched or printed: notes, passwords, TOTP, SSH keys, card data, hidden field values, any field value, URL query/fragment; URL paths are used by `--url` only and never printed. `sites` shows `scheme://host[:port]`. Exit 6 = no match (one stderr line says the next step; it may suggest `--any`). Has-TOTP, id prefix and similar: `--format json` and `jq`. About 7 s per call (two `bw` calls).
- `bw-suggest [--format lines|json]` (default `lines`: hint, query, id, name, username, folder, usable; whole-vault scope like `bw-find`): run from the approved repository root; reads only `.git/config` remote hosts and variable names in `*.example`/`*.sample`/`*.template` files (regular files, top level, no symlinks, 256 KB cap); output is untrusted (`"untrusted_hint": true` in json).
- `bw-env-set KEY REF [FIELD]`: FIELD is only for a plain ITEM reference; with `bw://ITEM/FIELD` a third argument is a usage error (exit 2).
- `bw-unlock --ttl` and `bw-ssh-add --ttl`: 1m..7d, e.g. `30m`, `8h`, `2d` (a range the caller chooses from, not a cap).

## Use-case to script

| I need to... | Use |
|---|---|
| Put a credential in the project's real `.env` | `bw-env-set KEY ITEM [FIELD] [--file F] [--create]` |
| Put a Secrets Manager secret in `.env` | `bw-env-set KEY bws://SECRET-UUID` |
| Run tests, servers, migrations with secrets | `bw-run -e K=bw://item/field -- cmd` |
| Run a stdio MCP server that needs a key | MCP config `command: bw-run`, `args: [-e, KEY=bw://item/field, --, server]` (the operator adds it in local scope, for example with `claude mcp add --scope local`; the agent does not edit `.mcp.json`, and no value is ever written there) |
| curl with a bearer token | `bw-run -e TOK=bw://svc/password -- sh -c 'printf "header = \"Authorization: Bearer %s\"\n" "$TOK" \| curl -K - URL'` |
| gh CLI | `bw-run -e GH_TOKEN=bw://gh/password -- gh ...` |
| Private npm / pip registry | `bw-run -e NPM_TOKEN=bw://npm/password -- npm ...` |
| docker login | `bw-run --stdin bw://reg/password -- docker login -u USER --password-stdin REGISTRY` |
| Cloud CLI keys | `bw-run -e AWS_ACCESS_KEY_ID=bw://aws/username -e AWS_SECRET_ACCESS_KEY=bw://aws/password -- aws ...` (usernames are shown by `bw-find`: keep an access key ID in a custom field, `bw://aws/AWS_KEY_ID`, if it should stay out of that output) |
| Database client | `bw-run -e PGPASSWORD=bw://db/password -- psql ...` |
| Certificate, kubeconfig, service-account JSON, licence | `bw-file ITEM notes\|FIELD\|attachment:NAME --out PATH [--force]` |
| SSH key for git/ssh | `bw-ssh-add ITEM`, then `SSH_AUTH_SOCK=<printed path> git ...` |
| Log in to a website | `bw-fill-chrome ITEM --field SEL=FIELD ... [--totp SEL] [--submit SEL]` |
| Token shown once on a page | `bw-capture-chrome SEL ITEM FIELD` |
| Sign up for a new service | `bw-create NAME --url U --username U --generate`, then `bw-fill-chrome` |
| Rotate a password | `bw-set ITEM password --generate --keep-previous`, then `bw-fill-chrome` |
| Capture a CLI-printed token | `cmd \| jq -r .X \| bw-set ITEM FIELD --stdin` (print nothing else) |
| Find which entry holds a credential | `bw-find --format lines TERMS... [--any] [--user S] [--url U] [--field NAME] [--type T]` (method and rules: [AGENT-SEARCH.md](AGENT-SEARCH.md)) |
| Guess which entries a repo needs | `bw-suggest` |
| Check an entry has a field | `bw-find` output: `has_password`, `has_totp`, `has_notes`, `field_names`, `attachments` (json) |
| See which keys `.env` has | `env-toolkit report .env` (from ai-dotenv-cli-toolkit; shows names and the shape of each value: blank, placeholder or present) |
| Vault locked / not logged in | The script exits 3 / 4 with the reason (for `bw-run`: 125, with `(before run; code 3)` or `code 4` on stderr). Auto-unlock handles expiry in approved repos, also a lock that lands while a write or `--sync` waits its turn |
| Stale vault cache | `bw-status --sync` |
| A command failed for no clear reason | read `~/.local/state/bitward/failures.log` (time, tool, verb, exit code, seconds, class) |
| End of work | `bw-lock` |

## Out of scope

Permanent deletion or archiving of entries, `bw send`, exports, `bw serve`, clipboard, HTTP MCP header helper, Chrome real-profile mode, commit/push guard hooks.
