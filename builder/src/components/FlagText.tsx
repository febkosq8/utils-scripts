/** Text in which a line never ends in the middle of a flag, such as after the -- of --docker. */
export default function FlagText({ text }: { text: string }) {
	return text.split(/(--[a-z0-9][a-z0-9-]*)/).map((part, index) =>
		part.startsWith("--") && part.length > 2 ? (
			<span key={index} className="inline-block max-w-full">
				{part}
			</span>
		) : (
			part
		),
	);
}
