import { Button, Input } from "@febkosq8/arc";
import { cx } from "@rinzai/zen";
import { useRef } from "react";
import { FiX } from "react-icons/fi";

interface SearchFieldProps {
	label: string;
	value: string;
	className?: string;
	onChange: (value: string) => void;
}

/** A search box with a button that clears it. */
export default function SearchField({ label, value, className, onChange }: SearchFieldProps) {
	const field = useRef<HTMLDivElement>(null);
	const clear = () => {
		onChange("");
		field.current?.querySelector("input")?.focus();
	};
	return (
		<div ref={field} className={cx("relative", className)}>
			<Input
				type="search"
				aria-label={label}
				placeholder={label}
				// The browser's own clear button is not in every browser.
				className="h-10! w-full pr-10! [&::-webkit-search-cancel-button]:hidden"
				value={value}
				onChange={(event) => onChange(event.target.value)}
			/>
			{value !== "" && (
				<Button
					type="button"
					variant="ghost"
					size="icon-sm"
					aria-label="Clear the search"
					title="Clear the search"
					className="absolute! top-1/2 right-1 -translate-y-1/2"
					onClick={clear}
				>
					<FiX aria-hidden="true" />
				</Button>
			)}
		</div>
	);
}
