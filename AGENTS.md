# Agent Guidance

## Purpose

This repository is a public collection of utilities and scripts for setup, maintenance, development, and operations tasks.

## Repository principles

- Keep scripts small, focused, and easy to understand.
- Prefer non-destructive behavior and make destructive actions explicit.
- Never commit credentials, tokens, private keys, personal data, or environment-specific secrets.
- Do not add hard-coded machine paths or assumptions when a portable equivalent is available.
- Preserve cross-platform compatibility when practical.
- Add prerequisites and usage instructions when they are needed to run a script safely.

## Scripts

- Place scripts under their primary category in `scripts/` (for example, `scripts/ssh/`), not in top-level platform folders.
- Keep platform variants, shared files, and documentation together in the category folder; use the same task-oriented basename with platform-specific extensions when possible.
- Use clear, descriptive filenames.
- Include a brief purpose and usage section in script comments or nearby documentation.
- Document downloading and running the current script from the repository's `main` branch as the default and only invocation; do not add local-checkout invocation instructions unless explicitly requested.
- Use raw GitHub URLs that point to this repository's `main` branch for scripts and their public companion files.
- Validate arguments and fail with useful errors.
- Avoid unrelated changes and side effects outside the script's stated purpose.
- Clean up temporary files created during execution.

## Options files

Each script folder has an `options.json` that follows `options.schema.json` at the repository root. A static website reads it to build the command for the options a user picks.

- List every script in the folder and every option its argument parser accepts, except `-h`/`--help`.
- Update it in the same change whenever a script's options, defaults, run command or README wording change.
- Keep `baseCommand` and `commandTemplate` the same as the README's run command; `{args}` is where the chosen options go.

## README index

Keep the category-based Script index in `README.md` accurate:

- Add each public script to the index.
- Provide its name, supported platforms, and a concise description.
- Link to the task README, which links to the individual files.
- Remove entries for scripts that are deleted or renamed.
- Do not add placeholder entries.
- Every script `README.md` must include a `What does this script do?` section describing the script's purpose.
- The repository-level `README.md` must include a `What does this repository do?` section.

## Validation

Before finishing a script change:

1. Review the script for accidental destructive behavior or secret exposure.
2. Run the smallest relevant syntax check or test.
3. Test documented usage with safe inputs.
4. Update `README.md` if a script was added, renamed, or removed.
5. Update the folder's `options.json` if an option, default or run command changed.
