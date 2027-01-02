import { showStep, type NumberedStep } from "@builder/helpers/xray";
import { useRef } from "react";
import { FiChevronDown, FiList } from "react-icons/fi";

/** A list of all steps that stays below the header while the page scrolls. A click on a step goes there. */
export default function XrayStepList({ steps }: { steps: NumberedStep[] }) {
	const list = useRef<HTMLDetailsElement>(null);

	const goToStep = (stepId: string) => {
		if (list.current) list.current.open = false;
		showStep(stepId);
	};

	return (
		<nav aria-label="Steps" className="sticky top-16 z-30 -my-2 bg-background py-2">
			<details
				ref={list}
				className="group/list relative rounded-lg border border-border"
				onKeyDown={(event) => {
					if (event.key !== "Escape" || !list.current?.open) return;
					list.current.open = false;
					list.current.querySelector("summary")?.focus();
				}}
			>
				<summary className="flex min-h-11 cursor-pointer list-none items-center gap-2 rounded-lg px-3 font-bold hover:text-primary focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none [&::-webkit-details-marker]:hidden">
					<FiList aria-hidden="true" className="size-4 shrink-0" />
					Go to one of the {steps.length} steps
					<FiChevronDown aria-hidden="true" className="ml-auto size-4 shrink-0 group-open/list:rotate-180" />
				</summary>
				{/* It lies over the page, so nothing moves when it opens. The columns are in a box of their own, as they would grow
				to the side when they had the limit of the height. */}
				<div className="absolute inset-x-0 top-full mt-1 max-h-[60dvh] overflow-y-auto rounded-lg border border-border bg-background p-2 shadow-lg">
					<ol className="list-none gap-x-6 sm:columns-2 lg:columns-3">
						{steps.map(({ id, step }) => (
							<li key={id} className="break-inside-avoid">
								<button
									type="button"
									className="flex w-full cursor-pointer gap-2 rounded-md px-2 py-1.5 text-left text-sm hover:text-primary focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none focus-visible:ring-inset"
									onClick={() => goToStep(id)}
								>
									<span className="w-6 shrink-0 text-right text-muted-foreground tabular-nums">
										{id.replace("step-", "")}.
									</span>
									<span className="min-w-0 wrap-break-word">{step.title}</span>
								</button>
							</li>
						))}
					</ol>
				</div>
			</details>
		</nav>
	);
}
