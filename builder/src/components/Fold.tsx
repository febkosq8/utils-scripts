import { cx } from "@rinzai/zen";
import type { ReactNode } from "react";
import { FiChevronRight } from "react-icons/fi";

interface FoldProps {
	title: string;
	className?: string;
	children: ReactNode;
}

/** A part that is folded until the user opens it. The search of the browser finds its text too. */
export default function Fold({ title, className, children }: FoldProps) {
	return (
		<details className={cx("group/fold rounded-lg border border-border", className)}>
			<summary className="flex min-h-11 cursor-pointer list-none items-center gap-2 rounded-lg px-3 py-2 font-bold hover:text-primary focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none [&::-webkit-details-marker]:hidden">
				<FiChevronRight aria-hidden="true" className="size-4 shrink-0 group-open/fold:rotate-90" />
				{title}
			</summary>
			<div className="flex flex-col gap-4 p-3 pt-1">{children}</div>
		</details>
	);
}
