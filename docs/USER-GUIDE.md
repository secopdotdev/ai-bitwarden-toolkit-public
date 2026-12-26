# ai-bitwarden-toolkit user guide

Let an agent use your Bitwarden credentials ("machine credentials": API tokens, service accounts, database passwords, SSH keys, certificates, web logins) **without the value being printed into its session**. The agent names a credential; a small script fetches it from your vault and delivers it straight to where it is needed.

Every command has built-in help: `bw-NAME --help` prints a short description, usage and exit codes, instantly, without touching the vault. `bw-help` prints the agent guide, `bw-help --list` lists the commands, `bw-help bw-NAME` runs that command's help.

Contents: [Quickstart](#quickstart) · [How it works](#how-it-works) · [Put credentials in the vault](#1-put-credentials-in-the-vault) · [Find them](#2-find-a-credential) · [Use them](#3-use-a-credential) · [Session](#4-the-session-lock-unlock-expiry) · [Exit codes](#exit-codes) · [Troubleshooting](#troubleshooting) · [Do and don't](#do-and-dont)

## Quickstart

**Once per machine (you, in a terminal; the agent cannot do these):**

```bash
export PATH="$PATH:/path/to/ai-bitwarden-toolkit/bin"   # put bin/ on PATH (add to ~/.bashrc)
bw-enroll                                    # store master password + API key, encrypted with Windows DPAPI
bw-login                                     # only if `bw` is not logged in yet
cd ~/your-repo && bw-approve                 # allow agents in this repo (click Yes in the Windows dialog)
```

Then: put the credentials the agent may use in the vault folder **`claude`** (Bitwarden web/desktop app), and tell your agent to run `bw-help` and follow what it prints (the guide [AGENT-GUIDE.md](../AGENT-GUIDE.md); a snippet for your agent instructions is in the [README](../README.md#tell-your-agent)).

**What the agent runs (you can run them too):**

| I want to... | Command |
|---|---|
| see what exists (names, usernames, sites; never values) | `bw-find --format lines [TERMS...]` |
| let the toolkit guess which entries this repo needs | `bw-suggest` |
| put a credential into the project's ignored `.env` | `bw-env-set GH_TOKEN github --create` |
| run a command with a credential in its environment | `bw-run -e GH_TOKEN=bw://github/password -- gh pr list` |
| write a cert / kubeconfig / key file | `bw-file kube notes --out ./out/kubeconfig` |
| use an SSH key | `bw-ssh-add deploy-key --ttl 1h`, then `SSH_AUTH_SOCK=<printed path> git ...` |
| log in to a website in Chrome | `bw-fill-chrome site --field '#user=username' --field '#pw=password' --totp '#otp' --submit '#go'` |
| save a token shown on a web page | `bw-capture-chrome '#token' site api-token` |
| create an entry with a generated password | `bw-create NAME --url https://svc.example --username bot --generate` |
| rotate / set one field | `bw-set ITEM password --generate --keep-previous` |
| attach a file to an entry | `bw-attach ITEM ./cert.pem` |
| delete an entry (to the trash, 30 days) or one attachment | `bw-delete ITEM`, `bw-delete ITEM --attachment ATTACHMENT-ID` (attachments: permanent) |
| undo a delete | `bw-restore UUID` (the UUID `bw-delete` printed) |
| rename an entry (only the name changes) | `bw-rename ITEM NEW-NAME` (undo: rename back) |
| check state (unlocked? approved? last sync) | `bw-status` (add `--sync` to pull new vault changes) |
| end of work | `bw-lock` |

Not found something you just added or moved? `bw-status --sync`, then search again.

## How it works

- **You approve, the agent uses.** `bw-enroll` stores your vault keys encrypted with Windows DPAPI (they only work in your Windows login). `bw-approve` allows one repository. After that the agent unlocks the vault by itself when it needs to. The session key lives in the kernel keyring and expires (default 8 hours).
- **Scoped.** Only entries in the vault folder `claude` (and subfolders such as `claude/prod`) are released, and never entries with master-password re-prompt or in the trash.
- **Values move through pipes and environment**, not command-line arguments, and the scripts do not print them. File writes go only to git-ignored, untracked, owner-only files inside the approved repository.
- **Fails closed.** Locked vault, unapproved repo or wrong web page gives an exit code and releases nothing. The agent is told to stop and ask you.

This prevents accidents and prompt-injection mistakes. It is not a barrier against a deliberately hostile process running as you; see "Known limits" in the [README](../README.md).

### References

Commands take either an **entry** (`github`: its exact name, or its UUID) or a **reference**:

| Form | Meaning |
|---|---|
| `bw://ITEM` | the `password` of entry ITEM |
| `bw://ITEM/FIELD` | FIELD = `password`, `username`, `totp` (current code), `notes`, `uri`, `ssh-key`, or a **custom field name** (`field:NAME` forces a custom field) |
| `bws://SECRET-UUID` | a Bitwarden Secrets Manager secret |

ITEM must be the **exact** entry name or its UUID. A partial name is refused (exit 6). Use the `id` that `bw-find` prints when names are long or duplicated.

## 1. Put credentials in the vault

1. In Bitwarden, create a **Login** (or Secure Note for certificates and keys) in the folder `claude`. Subfolders (`claude/prod`) are fine.
2. Give it a **descriptive, unique name** that follows [Naming entries](#naming-entries): `System kind | Scope | Role`. Search looks at the name, username, URL host, folder and custom field names (see [Find](#2-find-a-credential)), never at notes or field values, so the words you will search for must be in the name, the URL or a field name.
3. Fill what the use needs:
   - password / token in **Password**; the account in **Username**;
   - the website address(es) in **URI** (needed for `bw-fill-chrome`, and for `bw-find --url`);
   - TOTP seed in the authenticator key field (`bw-fill-chrome --totp` or `bw://ITEM/totp`);
   - extra values (an access-key ID, a region, a second token) as **custom fields**; give each a clear name (`AWS_KEY_ID`) and read it with `bw://ITEM/AWS_KEY_ID`. Field names are searchable and printed, field values never are. Use a custom field for anything that should not appear in `bw-find` output (usernames *are* shown).
   - SSH private key in the SSH key field or Notes; certificates, kubeconfigs, JSON key files in Notes or as an attachment.
4. Leave **master-password re-prompt off**. The toolkit refuses to use an entry with re-prompt, on purpose (exit 5); `bw-find` and `bw-suggest` still list its name, username and sites.
5. After adding, moving or renaming entries elsewhere, run `bw-status --sync` once: the toolkit reads a local vault cache.

### Naming entries

Name every entry `System kind | Scope | Role`, three parts separated by ` | `.

- **System kind**: the vendor or product, plus a plain kind word when the product name does not say what the thing is: `OPNsense firewall`, `iDRAC bmc`, `Talos kubernetes`, `Tailscale tailnet`, `TP-Link switch`, `ESXi hypervisor`.
- **Scope**: a stable place, tenant or purpose: `prod`, `home`, `lab`, a tenant name. Never a bare IP address (put the host or IP in the **URL** field and find it with `bw-find --url`).
- **Role**: spelled out, 4 or more characters: `read-only`, `operator`, `read-write`, `admin`, `root`, `api-token`, `oauth-client`, `ssh-key`, `passphrase`, `service-account NAME`. Keep short codes such as `ro` in the **Username** field.

Hard rules:

1. **No `/`** in a name. `bw://ITEM/FIELD` splits at the first `/`, so such an entry cannot be read by name.
2. **No leading or trailing space**, printable ASCII only, at most 120 characters, not shaped like a UUID; `bw-create` and `bw-rename` refuse the rest (`|`, `( )`, `+`, `@` and `.` inside a name are fine).
3. **No dates or version tags** (`2026`, `v2`, `FINALv2`): they go stale and make two entries look alike. Rotate the value, not the name.
4. **Unique across the whole vault**, not just the folder (`bw-create` refuses a name that exists anywhere).
5. Under 80 characters. Exception: a **vendor display name** that people search for in the vendor's own portal (an Azure or Entra enterprise application, a Cloudflare API token, a Tailscale OAuth client) is copied unchanged as the Scope, and the whole name may reach 120 characters. A vendor name with a `/` or a non-ASCII character cannot be copied unchanged: replace those characters (for example `-` for `/`, `e` for `é`). Example: `Entra application | Acme Directory - User and Group Sync | oauth-client`.

Patterns by credential class:

| Class | Pattern | Example |
|---|---|---|
| Self-hosted service login | `System kind \| scope \| role` | `OPNsense firewall \| home \| operator` |
| Cloud or SaaS portal login | `Vendor portal \| tenant \| role` | `Cloudflare portal \| acme \| admin` |
| API key, token, OAuth client | `Vendor API \| purpose \| permission token-kind` | `Cloudflare API \| dns \| read-write api-token` |
| Machine or service account | `System \| scope \| role service-account` | `vCenter \| home \| read-only service-account` |
| SSH key or certificate | `SSH key \| host or purpose \| owner` | `SSH key \| lab-vms \| claude` |
| Config bundle or `.env` | `Config \| system \| what` | `Config \| Talos kubernetes \| client-configs` |
| Backup passphrase | `Backup passphrase \| system \| repo` | `Backup passphrase \| restic \| web-stack` |
| Per-resource entry | `Class \| resource` | `VM root \| prod-web01` |
| Throwaway test entry | `tmp \| purpose` | `tmp \| probe` |

**Why the search needs help.** `bw-find` ignores case, accents, `-`, `_`, `.` and spaces on both sides, so `read only`, `read-only` and `readonly` find the same entry. It matches whole terms as substrings (all terms must match; `--any` makes it OR) of the name, username, URL host, folder, custom field names and type. It never searches notes or field values. Three effects to design around:

- **Missing words.** A query for `firewall`, `router`, `kubernetes`, `switch`, `hypervisor`, `bmc`, `ipmi`, `tailnet` or `token` finds nothing when only the product name (OPNsense, Talos, iDRAC) is in the name. Put the kind word in the name, and for a synonym add a custom field named `aka-WORD`: `printf x | bw-set NAME field:aka-router --stdin`. The value must not be empty (`bw-set` refuses it) and the field is stored as hidden; only its name is searched. Add at most three per entry.
- **Noise from short words.** `ro`, `vm` or `key` match far more entries than you mean. Use whole role words, or pair a short word with the system (`vcenter ro`).
- **IPs collide.** Dots are ignored, so `192.0.2.1` also matches `192.0.2.10` and `192.0.2.101`. Search an address with `bw-find --url HOST`, which compares the host exactly.

**Notes template** (for people; the search ignores notes, and never put a secret value there):

```
what: one line, what this credential is for
used-by: repo and variable that read it (for example acme-api, ACME_API_TOKEN)
rotate: when and how
replaces: the old entry name, if any
```

Existing entries are not renamed automatically; `bw-rename ITEM NEW-NAME` renames one (a live entry in `claude` or below with re-prompt off; only the name changes, so fields, notes, URIs and attachments stay; it refuses a name that any live entry already has, and the new name must be 1 to 120 printable ASCII characters: no `/`, no leading or trailing space, no leading `-`, not shaped like a UUID, no tab, newline, control or non-ASCII character; undo by renaming back, but only if the old name meets those rules, otherwise bw-rename prints a note after the rename and the undo is done in the Bitwarden app). For a batch, run the renames one at a time and stop at the first non-zero exit; a failure after the write says whether the name is now the new one or unchanged. After upgrading `bw`, try a rename on a throwaway entry before a rename batch. A rename breaks every `bw://OLD NAME/FIELD` reference, so search the consumer repos for the old name first.

You can also let the agent create entries: `bw-create NAME --url U --username U --generate` (vault write; refuses a name that already exists anywhere in the vault).

## 2. Find a credential

```bash
bw-find --format lines               # every entry in the vault, one line each (id, name, username, type, sites, folder, usable)
bw-find --format lines github        # "github" in name, username, URL host, folder, field name or type
bw-find github ci                    # both terms must hit (AND); add --any for either, best first
bw-find --url example.test:8443/api  # host, port and path prefix
bw-find --user ci-bot --type login   # username contains, item type
bw-find --field GH_ORG --format ids  # has a custom field of that name; one id per line
bw-find db --folder claude/prod --limit 5   # --folder: that folder and below, any folder
bw-suggest                           # entries that probably belong to this repository
```

The default output is a JSON array (for scripts and `jq`; `--format lines` is the compact form agents use). No value ever appears:

```json
[{"id":"0b9c...","name":"github-ci","folder":"claude","sites":["https://github.com"],
  "username":"ci-bot","has_password":true,"has_totp":false,"has_notes":false,"field_names":["GH_ORG"],
  "type":"login","field_types":[{"name":"GH_ORG","type":"text"}],"has_attachments":true,"attachments":[{"id":"9f3a...","name":"old-cert.pem","size":1234}],"matched":["name"],
  "reprompt":false,"usable":true,"creation_date":"2026-01-01T00:00:00.000Z","revision_date":"2026-01-02T00:00:00.000Z","password_revision_date":null}]
```

`attachments` lists each attachment as `{"id","name","size"}` (`size` is the byte size Bitwarden stores, which is the encrypted size and so larger than the file, `null` when unknown; no URL or key is ever shown; `[]` when there is none), so a stray attachment can be identified before `bw-delete ITEM --attachment ID`. `--format lines` and `ids` are unchanged. `sites` entries are `scheme://host[:port]`; paths are dropped, and a stored URI whose userinfo cannot be told from a host (a password with `@` and then `/`, `?` or `#`) is left out entirely. For anything without a flag (has a TOTP, UUID prefix) use `jq`: `bw-find --format json | jq '.[]|select(.has_totp)|.id'`.

Rules (full description: [AGENT-SEARCH.md](AGENT-SEARCH.md)):

- **Searching sees the whole vault; using a secret does not.** Lookups cover every folder, entries with no folder and re-prompt entries (trashed entries are never returned), so you can find a credential and decide to move it. `usable` is `true` only for entries in folder `claude` (or below) with re-prompt off; for any other entry `bw-run`, `bw-env-set`, `bw-file` and the rest refuse with exit 5 until you move it into `claude` (and, for re-prompt, turn re-prompt off). `folder` is `null` (empty in `lines`) when the entry has no folder. The dates are `creation_date`, `revision_date` and `password_revision_date` (or `null`): ages only, no values.
- Each word is a term and **all** must match (`--any`: at least one, ranked). A term is looked for in the entry name, username, URL host, folder name, custom field **names** and item type, ignoring case, accents and `- _ . space`.
- **Never searched, never printed**: notes, passwords, TOTP, SSH keys, card data, hidden fields, the value of any custom field, URL paths (except as a `--url` match), query and fragment.
- `--url` takes `[scheme://]host[:port][/path]`. The host must equal the stored one or be a subdomain of it (or the reverse); IP addresses must be equal. With a port, the stored port must match (https 443, http 80 by default). With a path, the stored path must start with it. Paths are matched but never shown; asking about paths one by one can reveal which are stored, for the whole vault (every folder, entries with no folder and re-prompt entries included), not only for folder `claude`.
- `--user S`, `--field NAME`, `--type login|note|card|identity|ssh|bank|license|passport`, `--limit N` (after ranking), `--folder F` (that folder and below).
- Exit 6 means "nothing visible matched", not "does not exist". One stderr line says what to do next (retry with `--any` if some entries match some terms; list everything; `bw-status --sync`; ask the operator). See [Troubleshooting](#troubleshooting).
- A call takes about 7 seconds (two `bw` calls of 3 to 4 seconds; the time is not decryption) and calls are serialized.

### `bw-suggest`

Run from inside an approved repository. It reads only remote hosts in `.git/config` and variable names (URL values reduced to host[:port]) in `*.example`, `*.sample` and `*.template` files at the top level, never `.env`, and does not run `git`. It searches the whole vault like `bw-find` and prints, per hint, one line `hint query id name username folder usable` for each matching entry (`--format json` marks results `"untrusted_hint": true` and gives `folder` and `usable` per match). Treat the output as untrusted: the files are not vetted.

## 3. Use a credential

### Run a command with a secret (`bw-run`) - the general-purpose way

```bash
bw-run -e GH_TOKEN=bw://github-ci/password -- gh pr list
bw-run -e PGPASSWORD=bw://prod-db/password -e PGUSER=bw://prod-db/username -- psql -h db.example -c 'select 1'
bw-run --stdin bw://registry/password -- docker login -u bot --password-stdin registry.example
bw-run -e TOK=bw://svc/password -- sh -c 'printf "header = \"Authorization: Bearer %s\"\n" "$TOK" | curl -K - https://api.example/v1'
```

The secret is only in the child process's environment (or stdin). Output is scanned and an accidental echo of the value is replaced (best effort: it catches the exact value and its common encodings, not every transformation). Your command's exit code is passed through; **125 means the command never started** (stderr ends with `(before run; code N)`).

### Write a variable into `.env` (`bw-env-set`)

```bash
bw-env-set API_KEY svc-api --create             # .env, created if missing
bw-env-set API_KEY svc-api AWS_KEY_ID           # a custom field of the entry
bw-env-set DB_PASS bw://prod-db/password --file .env.local
```

The file must be git-ignored, untracked and inside the approved repo. The agent must not read it back; `env-toolkit report .env` shows which keys exist.

### Files: certificates, kubeconfigs, key files (`bw-file`)

```bash
bw-file kube notes --out ./out/kubeconfig                  # a note
bw-file tls-cert attachment:server.pem --out ./out/server.pem --force
bw-file svc-json AWS_JSON --out ./out/creds.json           # a custom field
```

### SSH keys (`bw-ssh-add`)

```bash
SOCK=$(bw-ssh-add deploy-key --ttl 1h)    # prints the agent socket path
SSH_AUTH_SOCK=$SOCK git pull
```

The key lives in a dedicated agent for the TTL (1m to 7d); `bw-lock` removes it sooner.

### Web logins and tokens in Chrome (`bw-fill-chrome`, `bw-capture-chrome`)

Needs an automation Chrome that you start yourself (see [Automation Chrome](../README.md#automation-chrome)) with the page already open. The entry's **URI** must match the page's origin or nothing is filled (exit 5).

```bash
bw-fill-chrome acme-api --field '#username=username' --field '#password=password' --submit '#login'
bw-fill-chrome site --field '#u=username' --field '#p=password' --totp '#code'
bw-capture-chrome '#api-token' site api-token      # stores the token shown on the page into the entry
```

Do not screenshot or snapshot the page after a fill.

### Create, rotate, attach

```bash
bw-create svc-new --url https://svc.example --username bot --generate=40
bw-set svc-new password --generate --keep-previous       # old value kept in hidden field previous-password
some-cli make-token | jq -r .token | bw-set svc-new api-token --stdin
bw-attach svc-new ./cert.pem
```

## 4. The session: lock, unlock, expiry

- Any command in an approved repo unlocks automatically from your enrolled keys. You never have to run `bw-unlock` (it exists for `--ttl` or `--interactive`).
- The session expires after 8 hours (`export BITWARD_TTL=4h` to change; 1m to 7d). At expiry the vault locks, the cached key is cleared and the SSH agent stops. The next command unlocks again.
- `bw-status` shows state (it never locks or unlocks anything); `bw-status --sync` pulls the latest vault. `bw-lock` ends the session now.
- If the Windows login session is unavailable, commands exit 3 (locked) and never prompt the agent.

## Exit codes

| Code | Meaning | What to do |
|---|---|---|
| 0 | ok | |
| 2 | usage error, or no terminal for an operator command | read `--help` for that command |
| 3 | locked | operator: `bw-enroll` / `bw-unlock --interactive`; check the Windows login session |
| 4 | unauthenticated | operator: `bw-login` |
| 5 | refused by policy (unapproved repo, entry outside `claude`, re-prompt entry, bad file target, wrong web origin) | operator decides; the agent must not work around it |
| 6 | not found, or ambiguous | see Troubleshooting; use the UUID for ambiguous names |
| 70 | internal error / required tool missing / timeout | rerun once; then check `bw-status` |
| 125 | `bw-run` only: the command never started | the code in `(before run; code N)` is one of the above |

## Troubleshooting

**`bw-find` says "not found (0 matches)" but I know the entry exists.** In order:

1. *Too many or too specific terms.* All terms must hit. Drop one, try a short distinctive word (`acme`), add `--any`, or run `bw-find` with no terms. Notes and field values are never searched.
2. *Stale cache.* Entries added or moved since the last sync are invisible. `bw-status --sync`, search again.
3. *In the trash.* Trashed entries are never returned (everything else, any folder or none, re-prompt or not, is searched). Restore it in the Bitwarden app. An entry that is found but has `usable` false is refused by the secret-use commands (exit 5) until it is in folder `claude` with re-prompt off.
4. *Name differs.* Punctuation and spaces are ignored but the letters must be there; use a single word from the name (`Read + Write | Acme | svc@corp.example` is found by `acme`).

**Exit 5 "this repo is not approved".** Run `bw-approve` in that repository (terminal + Windows Yes click). An approval covers the approved directory and everything below it: subdirectories, nested repos and submodules, worktrees inside it. A plain directory that is not a repo can be approved too, so approving `~/dev` covers every repo under it (`/`, `$HOME` and its ancestors are refused). Not covered: a worktree outside every approved directory, a sibling whose name only starts like an approved one, a path that reaches outside through a symlink (the physical path counts). A repo cloned or vendored under an approved directory inherits the approval. `bw-approve revoke` removes only the line you name; a nested line approved on its own stays. A subtree cannot be excluded from a parent approval: in a repo that only a parent line covers, `bw-approve revoke` exits 6 and names that parent line (revoke it to uncover the repo); after revoking a nested line the parent still covers it and revoke prints a warning naming it. `bw-approve list` marks `(current)`, `(covers current)` and `(plain: covers all below)` (a line with no `.git`), `(missing)` (the directory is gone) and `(never covers)` (`$HOME`, an ancestor of it, an empty or relative line). Do not approve a shared or very broad directory such as `/tmp` or `/mnt` (nothing refuses it). A stale line for `$HOME` or an ancestor never covers and can be removed with `bw-approve revoke` in that directory. File writes stay inside the repo you are in, not the approved parent. Edge: if an ancestor holds a `.git` (a dotfiles repo at `$HOME`), the non-repo directories below it count as inside that repo.

**Exit 3 / 4.** The vault is locked or the machine is logged out. If the Windows session is unlocked and `bw-enroll` was done, run `bw-status` to see which. Operator: `bw-unlock --interactive` or `bw-login`.

**A command seems to hang.** Each vault call takes about 7 seconds and holds a vault lock, so two scripts started together run one after the other. Calls are bounded (each `bw` call at most 120 s; `bw-status --sync` at most 300 s; the lock wait 120 s). Don't run them in parallel; wait, or check `bw-status` from another terminal. Help (`--help`, `-h`) never touches the vault and returns at once.

**"refusing" / "required tool missing" / XDG_RUNTIME_DIR errors (exit 2 or 70).** See Requirements in the [README](../README.md).

## Do and don't

- Do give the agent only references (`bw://item/field`) and entry names.
- Do put secrets in folder `claude` entries you are willing to let this agent use; no other vault entry is released. A Secrets Manager token, if enrolled, is separate: every secret it can read is usable (`bws://`), so give it a narrow token.
- Don't ask the agent to print, paste or commit a secret, or to read the files `bw-env-set` / `bw-file` wrote.
- Don't let the agent run `bw`, `keyctl`, `env` or `printenv` against credentials.
- Don't commit files that hold vault values (`.env` is ignored by default in this repo; keep yours ignored).
