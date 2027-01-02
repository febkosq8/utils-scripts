import CopyButton from "@builder/components/CopyButton";
import Fold from "@builder/components/Fold";
import { FileDetails } from "@builder/components/XrayFiles";
import { ConditionTags } from "@builder/components/XrayTags";
import { getShownParts, joinFiles, type NumberedStep } from "@builder/helpers/xray";
import type { Picks, Script } from "@builder/interfaces/Options";
import type { XrayEffect, XrayManual, XraySystem } from "@builder/interfaces/Xray";
import { Card, Tag } from "@febkosq8/arc";

const effectNames: Record<XrayEffect["kind"], string> = {
	package: "Package",
	service: "Service",
	download: "Download",
	firewall: "Firewall",
	user: "User",
	setting: "Setting",
	other: "Other",
};

// A value that the user must fill in, such as <userName>.
const PLACEHOLDER = /<[a-z][A-Za-z]*>/;

interface XrayStepCardProps {
	script: Script;
	activePicks: Picks;
	system: XraySystem | null;
	numberedStep: NumberedStep;
}

interface ManualBlockProps extends Pick<XrayStepCardProps, "script" | "activePicks"> {
	manual: XrayManual;
}

function ManualBlock({ script, activePicks, manual }: ManualBlockProps) {
	return (
		<div className="flex min-w-0 flex-col gap-2 text-sm">
			<div className="flex flex-wrap items-center gap-1.5">
				<Tag variant={manual.runAs === "root" ? "warning" : "secondary"}>
					{manual.runAs === "root" ? "Run as root" : "Run as your user"}
				</Tag>
				{manual.shell === "powershell" && <Tag variant="secondary">PowerShell</Tag>}
				<ConditionTags script={script} activePicks={activePicks} conditions={manual} />
			</div>
			{manual.note && <p>{manual.note}</p>}
			{manual.when && <p className="text-muted-foreground">{manual.when}</p>}
			{PLACEHOLDER.test(manual.code) && <p>Replace each part in &lt; &gt; with your own value first.</p>}
			<pre
				tabIndex={0}
				aria-label="Commands to do it by hand"
				className="max-h-96 overflow-auto rounded-md border border-border bg-background p-3 font-mono text-sm focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none"
			>
				{manual.code}
			</pre>
			<div>
				<CopyButton text={manual.code} label="Copy commands" variant="outline-primary" />
			</div>
		</div>
	);
}

/** One step: what it does, what it touches and how to do it by hand. */
export default function XrayStepCard({ script, activePicks, system, numberedStep }: XrayStepCardProps) {
	const { id, label, step } = numberedStep;
	const files = joinFiles(getShownParts(step, step.files, system).map((file) => ({ file, step: numberedStep })));
	const effects = getShownParts(step, step.effects, system);
	const manuals = getShownParts(step, step.manual, system);
	const shared = { script, activePicks };

	return (
		<Card
			id={id}
			tabIndex={-1}
			hoverable={false}
			role="group"
			aria-labelledby={`${id}-title`}
			className="flex min-w-0 scroll-mt-32 flex-col gap-3 focus:ring-2 focus:ring-ring focus:outline-none"
		>
			<div className="flex flex-col gap-1.5">
				<p className="text-sm text-muted-foreground">{label}</p>
				<h3 id={`${id}-title`} className="text-lg leading-6 font-bold wrap-break-word">
					{step.title}
				</h3>
				<div className="flex flex-wrap items-center gap-1.5 empty:hidden">
					<ConditionTags {...shared} conditions={step} />
				</div>
			</div>
			<div className="flex flex-col gap-1 wrap-break-word">
				<p>{step.what}</p>
				{step.why && <p className="text-sm text-muted-foreground">Why: {step.why}</p>}
				{step.when && <p className="text-sm text-muted-foreground">{step.when}</p>}
			</div>
			{files.length > 0 && (
				<div className="flex flex-col gap-2">
					<h4 className="text-sm font-bold">Files</h4>
					<ul className="flex flex-col gap-3 border-l-2 border-border pl-3">
						{files.map((joinedFile) => (
							<li key={joinedFile.path}>
								<FileDetails {...shared} joinedFile={joinedFile} />
							</li>
						))}
					</ul>
				</div>
			)}
			{effects.length > 0 && (
				<div className="flex flex-col gap-2">
					<h4 className="text-sm font-bold">Also changes</h4>
					<ul className="flex flex-col gap-3 border-l-2 border-border pl-3">
						{effects.map((effect, index) => (
							<li key={index} className="flex min-w-0 flex-col gap-1 text-sm">
								<div className="flex flex-wrap items-center gap-1.5">
									<Tag variant="secondary">{effectNames[effect.kind]}</Tag>
									<ConditionTags {...shared} conditions={effect} />
								</div>
								<span className="font-bold wrap-anywhere">{effect.name}</span>
								<p>{effect.action}</p>
								{effect.why && <p className="text-muted-foreground">Why: {effect.why}</p>}
								{effect.when && <p className="text-muted-foreground">{effect.when}</p>}
							</li>
						))}
					</ul>
				</div>
			)}
			{manuals.length > 0 && (
				<Fold title="Do it by hand">
					{manuals.map((manual, index) => (
						<ManualBlock key={index} {...shared} manual={manual} />
					))}
				</Fold>
			)}
		</Card>
	);
}
