import { Button } from "@febkosq8/arc";
import { useEffect, useState, type ComponentProps } from "react";
import { FiCheck, FiCopy } from "react-icons/fi";

interface CopyButtonProps extends Pick<ComponentProps<typeof Button>, "variant" | "disabled"> {
	text: string;
	label: string;
}

type CopyResult = "copied" | "failed" | null;

export default function CopyButton({ text, label, ...props }: CopyButtonProps) {
	const [result, setResult] = useState<CopyResult>(null);

	useEffect(() => {
		if (!result) return;
		const timer = setTimeout(() => setResult(null), 2000);
		return () => clearTimeout(timer);
	}, [result]);

	const copyText = async () => {
		try {
			await navigator.clipboard.writeText(text);
			setResult("copied");
		} catch {
			setResult("failed");
		}
	};

	const Icon = result === "copied" ? FiCheck : FiCopy;
	return (
		<Button type="button" size="sm" className="gap-2" onClick={() => void copyText()} {...props}>
			<Icon aria-hidden="true" />
			<span aria-live="polite">{result === "copied" ? "Copied" : result === "failed" ? "Could not copy" : label}</span>
		</Button>
	);
}
