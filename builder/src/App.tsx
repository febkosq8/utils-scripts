import Header from "@builder/components/Header";
import Notice from "@builder/components/Notice";
import { findScript, type ScriptLibrary } from "@builder/helpers/scripts";
import type { ScriptFolder } from "@builder/interfaces/Options";
import Home from "@builder/pages/Home";
import ScriptBuilder from "@builder/pages/ScriptBuilder";
import WrongPage from "@builder/pages/WrongPage";
import { GridLoader } from "@febkosq8/arc";
import { Suspense, use, useEffect } from "react";
import { FiInfo } from "react-icons/fi";
import { useLocation } from "react-router-dom";

function Page({ folders, page }: { folders: ScriptFolder[]; page: string }) {
	if (page === "/") return <Home folders={folders} />;
	const found = findScript(folders, page);
	// The key gives every script a page of its own, with nothing left from the one before.
	return found ? <ScriptBuilder key={page} folder={found.folder} script={found.script} /> : <WrongPage />;
}

function LoadedSite({ library }: { library: Promise<ScriptLibrary> }) {
	const { folders, isFallback } = use(library);
	const { pathname } = useLocation();

	useEffect(() => {
		window.scrollTo({ top: 0, behavior: "instant" });
		const scriptName = findScript(folders, pathname)?.script.name;
		document.title = scriptName ? `${scriptName} | utils-scripts builder` : "utils-scripts builder";
	}, [folders, pathname]);

	return (
		<div className="flex flex-col gap-6">
			{isFallback && (
				<Notice variant="info" icon={FiInfo} title="The newest options could not be loaded">
					<p>GitHub gave no usable answer. You see the options from the last update of this site.</p>
				</Notice>
			)}
			<Page folders={folders} page={pathname} />
		</div>
	);
}

function LoadingPage() {
	return (
		<div className="flex justify-center py-16">
			<GridLoader size={64} symbols={[]} label="Loading the scripts" />
		</div>
	);
}

export default function App({ library }: { library: Promise<ScriptLibrary> }) {
	return (
		<>
			<Header />
			<main className="mx-auto w-full max-w-6xl px-3 py-6 sm:px-6">
				<Suspense fallback={<LoadingPage />}>
					<LoadedSite library={library} />
				</Suspense>
			</main>
		</>
	);
}
