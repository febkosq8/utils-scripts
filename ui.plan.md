# Command builder UI plan

## Goal

A static website that lists every script in this repository, lets the user pick options, and shows the exact command to run. It reads the `options.json` files and has no server.

## What already exists

- **`options.schema.json`** at the repository root defines the shape of every `options.json`.
- **One `options.json` per script folder:**
  - `scripts/ssh/options.json`
  - `scripts/setup/options.json`
  - `scripts/setup/ubuntu/options.json`
  - `scripts/setup/proxmox/options.json`
- **`optcheck.py`**, a local test in the homelab test folder, checks each file against its script's real flags. It should move into the repository as the CI check (see [CI](#ci)).

## How the UI finds the options files

### Options

| Way | How it works | Good | Bad |
| --- | --- | --- | --- |
| Index file | A root `options.index.json` lists every `options.json` path. The UI fetches it first, then each file. | One request to find everything. No rate limit. Works on any static host. | Must be kept up to date. CI checks it. |
| GitHub tree API | `GET https://api.github.com/repos/febkosq8/utils-scripts/git/trees/main?recursive=1`, then keep paths ending in `/options.json`. | Nothing to maintain. | 60 requests an hour per visitor IP without a token. Breaks if the API changes. |
| Build-time bundle | The site build walks `scripts/**/options.json` and bundles them into the site. | No runtime fetches. Fully offline. | The site must be rebuilt and deployed on every script change. |
| jsDelivr listing | `https://data.jsdelivr.com/v1/packages/gh/febkosq8/utils-scripts@main?structure=flat` | No token, no maintenance. | A third party. `@main` is cached for up to 12 hours, so new options show late. |

### Recommendation

Use an **index file**, checked by CI.

```json
{
  "$schema": "./options.index.schema.json",
  "schemaVersion": 1,
  "files": [
    "scripts/ssh/options.json",
    "scripts/setup/options.json",
    "scripts/setup/ubuntu/options.json",
    "scripts/setup/proxmox/options.json"
  ]
}
```

- **Where:** repository root, as `options.index.json`.
- **Order:** the same as the Script index in `README.md`, so the UI order matches the docs.
- **Kept right by CI:** the check fails if a folder with scripts has no `options.json`, or if the index and the folders differ.
- **Fetch URLs:** `https://raw.githubusercontent.com/febkosq8/utils-scripts/main/<path>`. Raw GitHub sends `Access-Control-Allow-Origin: *`, so a page on any domain can fetch it. Raw files are cached for about 5 minutes.
- **If the site is hosted from this repository** (GitHub Pages), it can fetch the same paths relative to itself, with no cross-site requests.
- **Fallback:** if the index cannot be fetched, show an error with a link to the README. Do not fall back to the GitHub API, because its rate limit fails in ways that are hard to understand.

## Data model the UI reads

From `options.schema.json`, version 1.

- **Folder file:**
  - `folder`: the folder path from the repository root.
  - `title`: the section heading.
  - `readme`: a link to the folder README.
  - `scripts`: the scripts in the folder.
- **Script:**
  - `id`: the README anchor. Join it to `readme` to link to the script's docs.
  - `name` and `description`: shown on the script card.
  - `platforms`: used for filter chips, such as Linux, Ubuntu, Proxmox or Windows.
  - `runAs`: `root` (the command has `sudo` or must run as root) or `user`.
  - `baseCommand`: the command when no option is picked.
  - `commandTemplate`: the command with options. `{args}` is replaced. When it has no `{args}`, the script takes no options.
  - `notes`: short facts to show next to the command.
  - `options`: the script's options.
- **Option:**
  - `flag`
  - `type`: `boolean`, `string`, `number` or `choice`.
  - `valueName`: the input placeholder.
  - `description`
  - `group`: the section heading inside the form.
  - `default`: a value or a phrase such as "the next free ID".
  - `required`
  - `repeatable`: the flag can be given more than once.
  - `choices`: the allowed values for `choice`.
  - `pattern`, `min`, `max`: rules for a valid value.
  - `example`: a sample value for the input.
  - `requires`, `implies`, `conflicts`: links to other flags of the same script.
  - `warning`: a risk to show when the option is picked.

`schemaVersion` must be checked. If a file has a newer major version than the UI knows, skip that file and say so. Do not guess at fields you don't know.

## Building the command

1. **Start with no options:** with nothing picked, show `baseCommand`.
2. **Collect the options**, in the order they appear in `options` (this is the README order):
   - **boolean:** add the flag once when it is ticked.
   - **string and number:** add `flag value`.
   - **choice:** add `flag value`. If `repeatable`, add `flag value` once for each picked value, for example `--skip firewall --skip fail2ban`.
3. **Quote every value for POSIX sh:** wrap it in single quotes, and turn each `'` into `'\''`. Plain values such as `[A-Za-z0-9_./:@%+=,-]+` can stay bare, which keeps the command short. Never put a value in without quoting.
4. **Leave defaults out:** don't add an option whose value equals its numeric or string `default`. The command stays short and the script still behaves the same.
5. **Fill in the template:** replace `{args}` in `commandTemplate` with the joined args.
6. **PowerShell scripts** (`.ps1`) need PowerShell quoting instead: single quotes, with `'` doubled. No `.ps1` takes options today, so this can wait.

### Rules between options

- **`implies`:** when it is ticked, also tick the implied flag and lock it. Example: `--pnpm` implies `--node`. Still add only the flag the user picked, because the script turns on the rest itself.
- **`requires`:** show an error until each listed flag also has a value. Example: `--git-name` needs `--git-email`. Some needs are conditional, such as `--gateway` with a fixed `--ip`. Those are explained in the description, and the script checks them itself.
- **`conflicts`:** picking one unticks the other. Example: `--start-on-boot` and `--no-start-on-boot`. Show them as one three-state control: default, on, off.
- **`required`:** show it as required. Allow the command to be copied without it, because the script will ask. If `--defaults` is ticked, block copying, because the script then stops without it.
- **`--defaults`:** explain that the script then asks nothing. Keep it off by default.

### Validation

- **Patterns:** check `pattern` with JavaScript `RegExp`. The patterns are written in POSIX ERE style, which JavaScript reads the same way for what is used here.
- **Numbers:** check `min` and `max`.
- **Errors:** show each error beside its input, and keep the command box showing the last valid command.

## UX flow

1. **Script list:** the cards are grouped by folder `title`, with a search box and platform filter chips. Each card shows the name, description, platforms and a `runs as root` tag.
2. **Script page:**
   - On the left, the options grouped by `group`. Required options come first. Defaults show as placeholder text.
   - On the right, a sticky command box:
     - A copy button.
     - The `notes` underneath.
     - The `warning` of each picked option, in a warning style.
     - A link to the README section.
3. **Shareable links:** keep the picks in the URL, for example `#/setup/proxmox/ubuntu-container?user=me&docker=1&skip=firewall,fail2ban`. A link then rebuilds the same command.
4. **Copy feedback:** after copying, show "Copied". Remind the user to read the script first, with a link to its `url`.

## Hosting

- **Host:** GitHub Pages, from this repository: a `site/` folder, or a separate repository. The user creates and publishes the repository; the agent prepares the files only.
- **Code:** plain HTML, CSS and JavaScript, with no build step unless one is needed. The data is small: 4 files, about 25 KB.
- **No secrets:** no tracking, and no secrets anywhere. The site only reads public files.

## CI

Add one workflow that runs on every push to `main` and on pull requests:

1. **Validate the files:** check every `options.json` against `options.schema.json` with a real validator, such as `check-jsonschema`.
2. **Check flags and paths:** run the flag check (`optcheck.py`, moved into the repository as, for example, `tools/check-options.py`). Each script's parser flags must match its options file. URLs must match paths. Each `baseCommand` must contain its `url`.
3. **Check the index:** `options.index.json` must list exactly the folders that have scripts.
4. **Check the site:** if the site lives here, also run its tests. Build commands from fixture picks and compare them with expected strings. Cover quoting, repeatable flags, implies, conflicts and leaving defaults out.

## First steps when we start

1. Add `options.index.json` and its small schema.
2. Move `optcheck.py` into the repository, add the index check, and add the CI workflow.
3. Build the command-builder function and its tests first, with no UI.
4. Build the script list, then the script page, then shareable URLs.
5. Publish to GitHub Pages.

## Open questions

- **Site location:** this repository (`site/`) or a separate one?
- **Script-free folders:** should a folder that has only companion files (no runnable script) be left out of the index? Today none exists.
- **`--defaults` placement:** should the UI tick `--defaults` by default when every required option is set, so the command runs with no questions?
