import OptionField from "@builder/components/OptionField";
import SearchField from "@builder/components/SearchField";
import { groupControls, splitIntoSections, type OptionControl } from "@builder/helpers/controls";
import type { OptionGroup, Picks, Script } from "@builder/interfaces/Options";
import { Card, Tabs, TabsList, TabsPanel, TabsTab, Tag } from "@febkosq8/arc";
import { cx } from "@rinzai/zen";
import { Fragment, useState } from "react";
import { FiAlertCircle } from "react-icons/fi";

// With fewer options than this, a search box is only in the way.
const OPTIONS_FOR_SEARCH = 20;

interface OptionsCardProps {
	script: Script;
	picks: Picks;
	activePicks: Picks;
	errors: Map<string, string>;
	emptyRequiredFlags: string[];
	emptyGroup: OptionGroup | undefined;
	onPick: (flag: string, values: string[]) => void;
}

function getFlags({ option, offOption }: OptionControl): string[] {
	return offOption ? [option.flag, offOption.flag] : [option.flag];
}

function matchesSearch(control: OptionControl, searchText: string): boolean {
	const optionText = [...getFlags(control), control.option.description].join(" ").toLowerCase();
	return searchText.split(/\s+/).every((word) => optionText.includes(word));
}

export default function OptionsCard({
	script,
	picks,
	activePicks,
	errors,
	emptyRequiredFlags,
	emptyGroup,
	onPick,
}: OptionsCardProps) {
	const [search, setSearch] = useState("");
	const searchText = search.trim().toLowerCase();
	const groups = groupControls(script.options);

	const showControls = (controls: OptionControl[]) => (
		<div className="grid gap-x-6 gap-y-5 pt-2 md:grid-cols-2">
			{controls.map((control) => (
				<OptionField
					key={control.option.flag}
					script={script}
					control={control}
					picks={picks}
					activePicks={activePicks}
					errors={errors}
					onPick={onPick}
				/>
			))}
		</div>
	);

	const isInEmptyGroup = (controls: OptionControl[]) =>
		controls.flatMap(getFlags).some((flag) => emptyGroup?.flags.includes(flag));

	const hasEmptyRequired = (controls: OptionControl[]) =>
		isInEmptyGroup(controls) || controls.flatMap(getFlags).some((flag) => emptyRequiredFlags.includes(flag));

	const showSections = (controls: OptionControl[]) => (
		<div className="flex flex-col gap-4 pt-2">
			{splitIntoSections(controls).map((section) =>
				section.name ? (
					<Card
						key={section.name}
						hoverable={false}
						role="group"
						aria-label={section.name}
						className={cx(
							"flex min-w-0 flex-col gap-1",
							hasEmptyRequired(section.controls) ? "border-info! bg-info/5!" : "border-border!",
						)}
					>
						<Card.Header className="text-base!">{section.name}</Card.Header>
						{isInEmptyGroup(section.controls) && (
							<p className="flex gap-1.5 pt-1 text-sm">
								<FiAlertCircle aria-hidden="true" className="mt-0.5 size-4 shrink-0 text-info" />
								Pick at least one of these.
							</p>
						)}
						{showControls(section.controls)}
					</Card>
				) : (
					<Fragment key="no section">{showControls(section.controls)}</Fragment>
				),
			)}
		</div>
	);

	const foundControls = groups
		.flatMap((group) => group.controls)
		.filter((control) => matchesSearch(control, searchText));

	return (
		<Card hoverable={false} role="region" aria-label="Options" className="flex min-w-0 flex-col gap-3">
			<Card.Header className="text-xl!">Options</Card.Header>
			{script.options.length > OPTIONS_FOR_SEARCH && (
				<SearchField label="Find an option" value={search} onChange={setSearch} />
			)}
			{searchText !== "" &&
				(foundControls.length > 0 ? (
					showSections(foundControls)
				) : (
					<p className="text-muted-foreground">No option matches.</p>
				))}
			{searchText === "" && groups.length === 1 && showSections(groups[0].controls)}
			{searchText === "" && groups.length > 1 && (
				<Tabs defaultValue={groups[0].name}>
					<TabsList aria-label="Option groups">
						{groups.map((group) => {
							const groupFlags = group.controls.flatMap(getFlags);
							const pickCount = groupFlags.filter((flag) => flag in activePicks).length;
							const hasError = groupFlags.some((flag) => errors.has(flag));
							return (
								<TabsTab key={group.name} value={group.name} size="sm">
									{group.name}
									{(pickCount > 0 || hasError) && (
										<Tag variant={hasError ? "destructive" : "primary"}>{hasError ? "!" : pickCount}</Tag>
									)}
									{hasEmptyRequired(group.controls) && (
										<Tag
											title="A required option is empty"
											className="border-info! bg-info! px-1! text-info-foreground!"
										>
											<FiAlertCircle role="img" aria-label="A required option is empty" />
										</Tag>
									)}
								</TabsTab>
							);
						})}
					</TabsList>
					{groups.map((group) => (
						<TabsPanel key={group.name} value={group.name}>
							{showSections(group.controls)}
						</TabsPanel>
					))}
				</Tabs>
			)}
		</Card>
	);
}
