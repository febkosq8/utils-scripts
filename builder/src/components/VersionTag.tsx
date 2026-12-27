import type { Script } from "@builder/interfaces/Options";
import { Tag } from "@febkosq8/arc";

/** The version of a script. A click opens the script itself. */
export default function VersionTag({ script }: { script: Script }) {
	if (!script.version) return null;
	return (
		<a
			href={script.url}
			target="_blank"
			rel="noopener noreferrer"
			title="Open the script"
			aria-label={`Version ${script.version} of ${script.name}: open the script (opens in a new tab)`}
			className="relative z-10 flex shrink-0 rounded-full hover:ring-2 hover:ring-ring focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none"
		>
			<Tag variant="outline">v{script.version}</Tag>
		</a>
	);
}
