import type { Script } from "@builder/interfaces/Options";
import { Tag } from "@febkosq8/arc";

export default function ScriptTags({ script }: { script: Script }) {
	return (
		<div className="flex flex-wrap gap-1.5">
			{script.platforms.map((platform) => (
				<Tag key={platform} variant="secondary">
					{platform}
				</Tag>
			))}
			<Tag variant="outline">{script.runAs === "root" ? "Runs as root" : "Runs as your user"}</Tag>
		</div>
	);
}
