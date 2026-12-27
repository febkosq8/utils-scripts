import ScriptTags from "@builder/components/ScriptTags";
import VersionTag from "@builder/components/VersionTag";
import { getScriptPage, platforms, scriptFolders } from "@builder/helpers/scripts";
import type { Script } from "@builder/interfaces/Options";
import { Card, Input, Pill } from "@febkosq8/arc";
import { useState } from "react";
import { Link } from "react-router-dom";

export default function Home() {
	const [search, setSearch] = useState("");
	const [platform, setPlatform] = useState<string | null>(null);

	const searchWords = search.trim().toLowerCase().split(/\s+/);
	const isShown = (script: Script) => {
		const scriptText = `${script.name} ${script.description} ${script.path}`.toLowerCase();
		const isOnPlatform = platform === null || script.platforms.includes(platform);
		return isOnPlatform && searchWords.every((word) => scriptText.includes(word));
	};
	const shownFolders = scriptFolders
		.map((folder) => ({ folder, scripts: folder.scripts.filter(isShown) }))
		.filter(({ scripts }) => scripts.length > 0);

	return (
		<div className="flex flex-col gap-6">
			<div className="flex flex-col gap-2">
				<h1 className="typography-heading-3">Build your command</h1>
				<p className="text-muted-foreground">Pick a script, choose its options, and copy the command.</p>
			</div>
			<div className="flex flex-col gap-3 sm:flex-row sm:items-center">
				<Input
					type="search"
					aria-label="Find a script"
					placeholder="Find a script"
					className="h-10! w-full sm:max-w-xs"
					value={search}
					onChange={(event) => setSearch(event.target.value)}
				/>
				<div role="group" aria-label="Platform" className="flex flex-wrap gap-2">
					{[null, ...platforms].map((choice) => (
						<Pill
							key={choice ?? "all"}
							variant="outline"
							className="w-fit!"
							active={platform === choice}
							onClick={() => setPlatform(choice)}
						>
							{choice ?? "All"}
						</Pill>
					))}
				</div>
			</div>
			{shownFolders.length === 0 && <p className="text-muted-foreground">No script matches.</p>}
			{shownFolders.map(({ folder, scripts }) => (
				<section key={folder.folder} aria-label={folder.title} className="flex flex-col gap-3">
					<h2 className="typography-heading-4">{folder.title}</h2>
					<div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
						{scripts.map((script) => (
							<Link
								key={script.path}
								to={getScriptPage(folder, script)}
								className="rounded-lg focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none"
							>
								<Card className="flex h-full flex-col gap-2">
									<Card.Header className="flex-row! items-center! justify-between! gap-2 text-lg!">
										<span>{script.name}</span>
										<VersionTag script={script} />
									</Card.Header>
									<Card.Content className="text-sm leading-6!">{script.description}</Card.Content>
									<Card.Footer>
										<ScriptTags script={script} />
									</Card.Footer>
								</Card>
							</Link>
						))}
					</div>
				</section>
			))}
		</div>
	);
}
