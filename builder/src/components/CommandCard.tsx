import CopyButton from "@builder/components/CopyButton";
import FlagText from "@builder/components/FlagText";
import Notice from "@builder/components/Notice";
import { buildCommand, getImpliedFlags, picksToSearch } from "@builder/helpers/command";
import { getScriptPage } from "@builder/helpers/scripts";
import type { Picks, Script, ScriptFolder } from "@builder/interfaces/Options";
import { Button, Card, Divider, TextLink } from "@febkosq8/arc";

interface CommandCardProps {
	folder: ScriptFolder;
	script: Script;
	picks: Picks;
	errors: Map<string, string>;
	onReset: () => void;
}

export default function CommandCard({ folder, script, picks, errors, onReset }: CommandCardProps) {
	const hasPicks = Object.keys(picks).length > 0;
	const search = picksToSearch(script, picks);
	const page = `${window.location.href.split("#")[0]}#${getScriptPage(folder, script)}`;
	const impliedFlags = getImpliedFlags(script, picks);
	const riskyOptions = script.options.filter(
		(option) => option.warning && (option.flag in picks || impliedFlags.has(option.flag)),
	);

	return (
		<Card hoverable={false} role="region" aria-label="Command" className="flex flex-col gap-3">
			<Card.Header className="text-xl!">Command</Card.Header>
			<pre
				tabIndex={0}
				aria-label="The command to run"
				className="max-h-80 overflow-y-auto rounded-md border border-border bg-background p-3 font-mono text-sm wrap-anywhere whitespace-pre-wrap focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none"
			>
				<FlagText text={buildCommand(script, picks)} />
			</pre>
			<div className="flex flex-wrap gap-2">
				<CopyButton text={buildCommand(script, picks)} label="Copy command" disabled={errors.size > 0} />
				{script.options.length > 0 && (
					<>
						<CopyButton text={search ? `${page}?${search}` : page} label="Copy link" variant="outline-primary" />
						<Button type="button" size="sm" variant="ghost" disabled={!hasPicks} onClick={onReset}>
							Reset
						</Button>
					</>
				)}
			</div>

			{errors.size > 0 && (
				<Notice variant="destructive">
					<p className="font-bold">Fix this first</p>
					<ul>
						{[...errors].map(([flag, error]) => (
							<li key={flag}>
								<code className="font-bold">{flag}</code> <FlagText text={error} />
							</li>
						))}
					</ul>
				</Notice>
			)}
			{riskyOptions.map((option) => (
				<Notice key={option.flag} variant="warning">
					<code className="font-bold">{option.flag}</code> {option.warning}
				</Notice>
			))}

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
