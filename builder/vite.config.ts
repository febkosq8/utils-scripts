import tailwindcss from "@tailwindcss/vite";
import react from "@vitejs/plugin-react";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { defineConfig, type Plugin } from "vite";
import type { ScriptFolder } from "./src/interfaces/Options.ts";

const repositoryRoot = resolve(import.meta.dirname, "..");

/** Adds the version of each script to its options.json, from the version='1.2.3' line in the script itself. */
function scriptVersions(): Plugin {
	return {
		name: "script-versions",
		enforce: "pre",
		transform: {
			filter: { id: /\/scripts\/.*options\.json$/ },
			handler(code) {
				const folder: ScriptFolder = JSON.parse(code);
				for (const script of folder.scripts) {
					const scriptFile = resolve(repositoryRoot, script.path);
					this.addWatchFile(scriptFile);
					script.version = readFileSync(scriptFile, "utf8").match(/^version='([^']+)'$/m)?.[1];
				}
				return { code: JSON.stringify(folder), map: null };
			},
		},
	};
}

export default defineConfig({
	// Relative, so the build works on its own domain and in a subfolder such as GitHub Pages.
	base: "./",
	server: {
		port: 3000,
		// The options.json files are outside this folder.
		fs: { allow: [".."] },
	},
	build: {
		outDir: "build",
	},
	resolve: {
		dedupe: ["react", "react-dom"],
		alias: {
			"@builder": "/src",
		},
	},
	plugins: [scriptVersions(), react(), tailwindcss()],
});
