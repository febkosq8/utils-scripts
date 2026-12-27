import type { Script } from "@builder/interfaces/Options";
import { Tag } from "@febkosq8/arc";

export default function VersionTag({ script }: { script: Script }) {
	if (!script.version) return null;
	return (
		<Tag variant="outline" className="shrink-0">
			v{script.version}
		</Tag>
	);
}
