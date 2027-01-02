import { cx } from "@rinzai/zen";
import type { ReactNode } from "react";
import { FiChevronRight } from "react-icons/fi";

interface XrayRowProps {
	id?: string;
	/** In front of the title, such as 1. */
	number?: string;
	title: ReactNode;
	/** At most two lines below the title while the row is closed, such as when it happens. */
	hint?: string;
	/** Shows all of the hint, also while the row is open. For a hint that is nowhere else. */
	keepHint?: boolean;
	/** What must be seen while the row is closed. */
	tags?: ReactNode;
	/** A few words at the end of the row. */
	note?: string;
	/** For something that does not happen. */
	isMuted?: boolean;
	children: ReactNode;
}

/** A list of rows in one box. */
export function XrayRows({ children }: { children: ReactNode }) {
	return (
		<ol className="flex min-w-0 list-none flex-col divide-y divide-border rounded-lg border border-border">
			{children}
		</ol>
	);
}

/** A short row that opens for its details. Any number of rows can be open. The search of the browser finds their text too. */
export default function XrayRow({
	id,
	number,
	title,
	hint,
	keepHint = false,
	tags,
	note,
	isMuted = false,
	children,
}: XrayRowProps) {
	return (
		<li>
			{/* A row can be inside another one, so only its own details may turn the arrow and hide the hint. */}
			<details id={id} data-xray-row className="scroll-mt-32">
				<summary className="flex min-h-11 cursor-pointer list-none items-start gap-2 rounded-lg px-3 py-2.5 hover:bg-secondary/60 focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none focus-visible:ring-inset [&::-webkit-details-marker]:hidden">
					<FiChevronRight
						aria-hidden="true"
						className="mt-1 size-4 shrink-0 text-muted-foreground [details[open]>summary>&]:rotate-90"
					/>
					{number && <span className="w-7 shrink-0 text-right text-muted-foreground tabular-nums">{number}</span>}
					<div className="flex min-w-0 flex-1 flex-col gap-x-4 gap-y-1 md:flex-row md:items-center">
						<div className="min-w-0 flex-1">
							<div className={cx("font-medium wrap-anywhere", isMuted && "text-muted-foreground")}>{title}</div>
							{hint && (
								<p
									className={cx(
										"text-sm text-muted-foreground",
										!keepHint && "line-clamp-2 [details[open]>summary_&]:hidden",
									)}
								>
									{hint}
								</p>
							)}
						</div>
						{/* On a phone the tags and the note are one line, and on a wide page the note is a column. */}
						<div className="flex flex-wrap items-center gap-x-2 gap-y-1 empty:hidden md:contents">
							<div className="contents md:flex md:flex-wrap md:items-center md:justify-end md:gap-1.5">{tags}</div>
							{note && <span className="shrink-0 text-sm text-muted-foreground md:w-44 md:text-right">{note}</span>}
						</div>
					</div>
				</summary>
				<div className="flex min-w-0 flex-col gap-4 px-3 pt-1 pb-4 sm:pl-18">{children}</div>
			</details>
		</li>
	);
}
