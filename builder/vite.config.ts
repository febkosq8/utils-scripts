import tailwindcss from "@tailwindcss/vite";
import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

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
	plugins: [react(), tailwindcss()],
});
