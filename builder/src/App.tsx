import Header from "@builder/components/Header";
import { findScript } from "@builder/helpers/scripts";
import Home from "@builder/pages/Home";
import ScriptBuilder from "@builder/pages/ScriptBuilder";
import WrongPage from "@builder/pages/WrongPage";
import { useEffect } from "react";
import { useLocation } from "react-router-dom";

function Page({ page }: { page: string }) {
	if (page === "/") return <Home />;
	const found = findScript(page);
	// The key gives every script a page of its own, with nothing left from the one before.
	return found ? <ScriptBuilder key={page} folder={found.folder} script={found.script} /> : <WrongPage />;
}

export default function App() {
	const { pathname } = useLocation();

	useEffect(() => {
		window.scrollTo({ top: 0, behavior: "instant" });
		const scriptName = findScript(pathname)?.script.name;
		document.title = scriptName ? `${scriptName} | utils-scripts builder` : "utils-scripts builder";
	}, [pathname]);

	return (
		<>
			<Header />
			<main className="mx-auto w-full max-w-6xl px-3 py-6 sm:px-6">
				<Page page={pathname} />
			</main>
		</>
	);
}
