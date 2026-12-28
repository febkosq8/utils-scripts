import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { HashRouter } from "react-router-dom";
import App from "./App.tsx";
import { loadScriptLibrary } from "./helpers/scripts.ts";
import "./index.css";

const library = loadScriptLibrary();

createRoot(document.getElementById("root")!).render(
	<StrictMode>
		<HashRouter>
			<App library={library} />
		</HashRouter>
	</StrictMode>,
);
