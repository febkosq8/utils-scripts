import { AskedTag, DeletesTag, LockOutTag } from "@builder/components/XrayTags";
import { countWords, getDeletes, getShownParts, type NumberedStep, type XrayChoice } from "@builder/helpers/xray";

interface XraySummaryProps {
	stepCount: number;
	fileCount: number;
	/** The steps that happen, with those that every setup script has. */
	steps: NumberedStep[];
	choice: XrayChoice;
}

function Count({ count, name }: { count: number; name: string }) {
	const [number, ...words] = countWords(count, name).split(" ");
	return (
		<span className="whitespace-nowrap">
			<span className="text-xl font-bold tabular-nums">{number}</span> {words.join(" ")}
		</span>
	);
}

/** What a run does, in numbers. */
export default function XraySummary({ stepCount, fileCount, steps, choice }: XraySummaryProps) {
	const effectCount = steps.flatMap(({ step }) => getShownParts(step, step.effects, choice)).length;
	const deleteCount = steps.filter(({ step }) => getDeletes(step, choice) === "lasting").length;
	const lockOutCount = steps.filter(({ step }) => step.canLockOut).length;
	const askedCount = steps.filter(({ outcome }) => outcome.state === "asked").length;
	return (
		<div role="status" className="flex flex-wrap items-center gap-x-6 gap-y-2">
			<div className="flex flex-wrap items-baseline gap-x-4 sm:gap-x-6">
				<Count count={stepCount} name="step" />
				<Count count={fileCount} name="file" />
				<Count count={effectCount} name="other change" />
			</div>
			<div className="flex flex-wrap items-center gap-2 empty:hidden">
				{askedCount > 0 && <AskedTag stepCount={askedCount} />}
				{deleteCount > 0 && <DeletesTag deletes="lasting" stepCount={deleteCount} />}
				{lockOutCount > 0 && <LockOutTag stepCount={lockOutCount} />}
			</div>
		</div>
	);
}
