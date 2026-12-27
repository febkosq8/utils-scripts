import CopyButton from "@builder/components/CopyButton";
import FlagText from "@builder/components/FlagText";
import Notice, { NoticeOptions } from "@builder/components/Notice";
import { buildCommand } from "@builder/helpers/command";
import { getScriptPage } from "@builder/helpers/scripts";
import type { OptionGroup, Picks, Script, ScriptFolder } from "@builder/interfaces/Options";
import { Button, Card, Divider, TextLink } from "@febkosq8/arc";
import { cx } from "@rinzai/zen";
import { FiAlertCircle, FiAlertTriangle, FiXCircle } from "react-icons/fi";

interface CommandCardProps {
	folder: ScriptFolder;
	script: Script;
	picks: Picks;
	/** The part of the link after the ?. */
	search: string;
	isInteractive: boolean;
	errors: Map<string, string>;
	emptyRequiredFlags: string[];
	emptyGroup: OptionGroup | undefined;
	canReset: boolean;
	onReset: () => void;
}

export default function CommandCard({
	folder,
	script,
	picks,
	search,
	isInteractive,
	errors,
	emptyRequiredFlags,
	emptyGroup,
	canReset,
	onReset,
}: CommandCardProps) {
	const page = `${window.location.href.split("#")[0]}#${getScriptPage(folder, script)}`;
	const canCopy = errors.size === 0 && emptyRequiredFlags.length === 0 && !emptyGroup;
	const riskyOptions = script.options.filter((option) => option.warning && option.flag in picks);

	return (
		<Card hoverable={false} role="region" aria-label="Command" className="flex flex-col gap-3">
			<Card.Header className="text-xl!">Command</Card.Header>
			{isInteractive && <p className="text-sm">The script asks for each setting it needs in the terminal.</p>}
			{emptyRequiredFlags.length > 0 && (
				<Notice variant="info" icon={FiAlertCircle} title="Fill in the required options first">
					<NoticeOptions options={emptyRequiredFlags.map((flag) => ({ flag }))} />
				</Notice>
			)}
			{emptyGroup && (
				<Notice variant="info" icon={FiAlertCircle} title="Pick at least one of these">
					<p>
						<FlagText text={emptyGroup.reason} />
					</p>
					<NoticeOptions options={emptyGroup.flags.map((flag) => ({ flag }))} />
				</Notice>
			)}
			<pre
				tabIndex={0}
				aria-label="The command to run"
				// Until it can be copied with the button, it cannot be selected by hand either.
				className={cx(
					"max-h-80 overflow-y-auto rounded-md border border-border bg-background p-3 font-mono text-sm wrap-anywhere whitespace-pre-wrap focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none",
					!canCopy && "opacity-50 select-none",
				)}
			>
				<FlagText text={buildCommand(script, picks)} />
			</pre>
			<div className="flex flex-wrap gap-2">
				<CopyButton text={buildCommand(script, picks)} label="Copy command" disabled={!canCopy} />
				{script.options.length > 0 && (
					<>
						<CopyButton
							text={search ? `${page}?${search}` : page}
							label="Copy link"
							variant="outline-primary"
							disabled={!canCopy}
						/>
						{!isInteractive && (
							<Button type="button" size="sm" variant="ghost" disabled={!canReset} onClick={onReset}>
								Reset
							</Button>
						)}
					</>
				)}
			</div>

			{errors.size > 0 && (
				<Notice variant="destructive" icon={FiXCircle} title="Fix this first">
					<NoticeOptions options={[...errors].map(([flag, error]) => ({ flag, text: error }))} />
				</Notice>
			)}
			{riskyOptions.length > 0 && (
				<Notice variant="warning" icon={FiAlertTriangle} title="Know the risk">
					<NoticeOptions options={riskyOptions.map(({ flag, warning }) => ({ flag, text: warning }))} />
				</Notice>
			)}

			<p className="text-sm">
				Read it before you run it: <TextLink href={script.url} text="script" /> or{" "}
				<TextLink href={`${folder.readme}#${script.id}`} text="README" />.
			</p>
			{script.notes && script.notes.length > 0 && (
				<>
					<Divider />
					<ul className="list-disc space-y-1 pl-4 text-sm text-muted-foreground">
						{script.notes.map((note) => (
							<li key={note}>{note}</li>
						))}
					</ul>
				</>
			)}
		</Card>
	);
}
