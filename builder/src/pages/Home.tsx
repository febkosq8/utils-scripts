import ScriptTags from "@builder/components/ScriptTags";
import SearchField from "@builder/components/SearchField";
import VersionTag from "@builder/components/VersionTag";
import { getPlatforms, getScriptPage } from "@builder/helpers/scripts";
import type { Script, ScriptFolder } from "@builder/interfaces/Options";
import { Card, Pill } from "@febkosq8/arc";
import { useState } from "react";
import { Link } from "react-router-dom";

export default function Home({ folders }: { folders: ScriptFolder[] }) {
	const [search, setSearch] = useState("");
	const [platform, setPlatform] = useState<string | null>(null);

	const searchWords = search.trim().toLowerCase().split(/\s+/);
	const isShown = (script: Script) => {
		const scriptText = `${script.name} ${script.description} ${script.path}`.toLowerCase();
		const isOnPlatform = platform === null || script.platforms.includes(platform);
		return isOnPlatform && searchWords.every((word) => scriptText.includes(word));
	};
	const shownFolders = folders
		.map((folder) => ({ folder, scripts: folder.scripts.filter(isShown) }))
		.filter(({ scripts }) => scripts.length > 0);

	return (
		<div className="flex flex-col gap-6">
			<div className="flex flex-col gap-2">
				<h1 className="typography-heading-3">Build your command</h1>
				<p className="text-muted-foreground">Pick a script, choose its options, and copy the command.</p>
			</div>
			<div className="flex flex-col gap-3 sm:flex-row sm:items-center">
				<SearchField label="Find a script" className="w-full sm:max-w-xs" value={search} onChange={setSearch} />
				<div role="group" aria-label="Platform" className="flex flex-wrap gap-2">
					{[null, ...getPlatforms(folders)].map((choice) => (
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
							<Card key={script.path} className="flex h-full flex-col gap-2">
								<Card.Header className="flex-row! items-center! justify-between! gap-2 text-lg!">
									{/* This link covers the whole card. The version lies on top of it, with a link of its own. */}
									<Link
										to={getScriptPage(folder, script)}
										className="after:absolute after:inset-0 after:rounded-lg focus-visible:outline-none focus-visible:after:ring-2 focus-visible:after:ring-ring"
									>
										{script.name}
									</Link>
									<VersionTag script={script} />
								</Card.Header>
								<Card.Content className="text-sm leading-6!">{script.description}</Card.Content>
								<Card.Footer>
									<ScriptTags script={script} />
								</Card.Footer>
							</Card>
						))}
					</div>
				</section>
			))}
		</div>
	);
}
