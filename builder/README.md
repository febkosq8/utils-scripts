# utils-scripts builder

## What does this do?

A website, [utils-scripts.febkosq8.me](https://utils-scripts.febkosq8.me), that builds the command to run a script from this repository. Pick a script and copy the command. A script that asks questions opens in interactive mode; switch that off to choose the options here. It has no server, and it sends nothing anywhere.

It is made with [arc](https://github.com/febkosq8/arc), React and Tailwind CSS.

> [!NOTE]
> Your options are also in the address of the page, so a link gives someone else the same command. They are not hidden there.

## Run it on your computer

It needs Node.js 26 and pnpm. Run these in the `builder` folder.

```sh
# Install the packages
pnpm install
```

```sh
# Start it on http://localhost:3000
pnpm start
```

```sh
# Build the site into the build folder
pnpm build
```

## How it works

- The build reads every `options.json` in `scripts/`. A new script or option shows up by itself after the next build.
- The version of a script comes from its own `version='...'` line, also at build time.
- `src/helpers/command.ts` makes the command. It puts quotes around a value where the shell needs them.
- An address inside the site comes after a `#`, so any static host works, also in a subfolder.
