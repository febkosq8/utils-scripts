import FlagText from "@builder/components/FlagText";
import { Card } from "@febkosq8/arc";
import { cx } from "@rinzai/zen";
import type { ReactNode } from "react";
import type { IconType } from "react-icons";

const noticeColors = {
	info: { box: "border-info! bg-info/10!", icon: "text-info" },
	warning: { box: "border-warning! bg-warning/10!", icon: "text-warning" },
	destructive: { box: "border-destructive! bg-destructive/10!", icon: "text-destructive" },
};

interface NoticeProps {
	variant: keyof typeof noticeColors;
	icon: IconType;
	title: string;
	children: ReactNode;
}

/** A small box for something that must stand out: an icon, a title and what is under it. */
export default function Notice({ variant, icon: Icon, title, children }: NoticeProps) {
	const colors = noticeColors[variant];
	return (
		<Card hoverable={false} className={cx("flex gap-2 p-3! text-sm text-foreground!", colors.box)}>
			<Icon aria-hidden="true" className={cx("mt-0.5 size-4 shrink-0", colors.icon)} />
			<div className="flex min-w-0 flex-1 flex-col gap-2 wrap-break-word">
				<p className="font-bold">{title}</p>
				{children}
			</div>
		</Card>
	);
}

/** Options in a notice, each on its own line with its text below it. */
export function NoticeOptions({ options }: { options: { flag: string; text?: string }[] }) {
	return (
		<ul className="flex flex-col gap-2">
			{options.map(({ flag, text }) => (
				<li key={flag}>
					<code className="font-bold wrap-anywhere">{flag}</code>
					{text && (
						<p className="whitespace-pre-line">
							<FlagText text={text} />
						</p>
					)}
				</li>
			))}
		</ul>
	);
}
