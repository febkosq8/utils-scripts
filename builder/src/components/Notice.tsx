import { Card } from "@febkosq8/arc";
import { cx } from "@rinzai/zen";
import type { ReactNode } from "react";

const noticeColors = {
	warning: "border-warning! bg-warning/10!",
	destructive: "border-destructive! bg-destructive/10!",
};

/** A small box for something that must stand out. */
export default function Notice({ variant, children }: { variant: keyof typeof noticeColors; children: ReactNode }) {
	return (
		<Card hoverable={false} className={cx("p-2! text-sm wrap-break-word text-foreground!", noticeColors[variant])}>
			{children}
		</Card>
	);
}
