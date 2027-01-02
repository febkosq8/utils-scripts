# utils-scripts builder

## What does this do?

A website, [utils-scripts.febkosq8.me](https://utils-scripts.febkosq8.me), that builds the command to run a script from this repository. Pick a script and copy the command. A script that asks questions opens on **Interactive**; choose **Pick options** to set the options here. The **X-ray** tab shows what your command does in each step, which files it touches and why, and how to do it by hand. It can also show everything that the script can do. It has no server. It reads the option files from GitHub, but never sends what you pick.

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

- When the site opens, it reads every `options.json` from the `main` branch on GitHub. The list of these files comes from the build, so a new folder shows up after the next build.
- The build also keeps a copy of these files. If GitHub does not answer within a few seconds, or one file is of no use, the site shows all of them from that copy and says so.
- The X-ray of a script is in `xray/<scriptId>.json` next to its `options.json`, in the form of `xray.schema.json`. The site reads it in the same way, but only when someone opens the tab. A script without one has no tab. Change the file together with the script: the checks on GitHub fail while its `scriptVersion` is not the version of the script.
- `pnpm start` always uses the files on your computer, so you see your own changes.
- The version of a script comes from its own `version='...'` line, at build time.
- `src/helpers/command.ts` makes the command. It puts quotes around a value where the shell needs them.
- `src/helpers/outcome.ts` decides which steps of an X-ray happen with that command, which the script asks about, and which are skipped and why.
- An address inside the site comes after a `#`, so any static host works, also in a subfolder.
