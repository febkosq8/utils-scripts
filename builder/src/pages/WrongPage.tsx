import { PillLink } from "@febkosq8/arc";

export default function WrongPage() {
	return (
		<div className="flex flex-col items-center gap-4 py-16 text-center">
			<h1 className="typography-heading-3">This script does not exist</h1>
			<p className="text-muted-foreground">It may have a new name.</p>
			<PillLink href="#/" variant="primary">
				All scripts
			</PillLink>
		</div>
	);
}
