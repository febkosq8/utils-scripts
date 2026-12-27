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
			{script.version && <Tag variant="outline">v{script.version}</Tag>}
		</div>
	);
}
