import OptionField from "@builder/components/OptionField";
import { groupControls, type OptionControl } from "@builder/helpers/controls";
import type { Picks, Script } from "@builder/interfaces/Options";
import { Card, Input, Tabs, TabsList, TabsPanel, TabsTab, Tag } from "@febkosq8/arc";
import { useState } from "react";

// With fewer options than this, a search box is only in the way.
const OPTIONS_FOR_SEARCH = 20;

interface OptionsCardProps {
	script: Script;
	picks: Picks;
	errors: Map<string, string>;
	impliedFlags: Map<string, string>;
	onPick: (flag: string, values: string[]) => void;
}

function getFlags({ option, offOption }: OptionControl): string[] {
	return offOption ? [option.flag, offOption.flag] : [option.flag];
}

function matchesSearch(control: OptionControl, searchText: string): boolean {
	const optionText = [...getFlags(control), control.option.description].join(" ").toLowerCase();
	return searchText.split(/\s+/).every((word) => optionText.includes(word));
}

export default function OptionsCard({ script, picks, errors, impliedFlags, onPick }: OptionsCardProps) {
	const [search, setSearch] = useState("");
	const searchText = search.trim().toLowerCase();
	const groups = groupControls(script.options);

	const showControls = (controls: OptionControl[]) => (
		<div className="grid gap-x-6 gap-y-5 pt-2 md:grid-cols-2">
			{controls.map((control) => (
				<OptionField
					key={control.option.flag}
					control={control}
					picks={picks}
					errors={errors}
					impliedFlags={impliedFlags}
					onPick={onPick}
				/>
			))}
		</div>
	);

	const foundControls = groups
		.flatMap((group) => group.controls)
		.filter((control) => matchesSearch(control, searchText));

	return (
		<Card hoverable={false} role="region" aria-label="Options" className="flex min-w-0 flex-col gap-3">
			<Card.Header className="text-xl!">Options</Card.Header>
			{script.options.length > OPTIONS_FOR_SEARCH && (
				<Input
					type="search"
					aria-label="Find an option"
					placeholder="Find an option"
					value={search}
					onChange={(event) => setSearch(event.target.value)}
				/>
			)}
			{searchText !== "" &&
				(foundControls.length > 0 ? (
					showControls(foundControls)
				) : (
					<p className="text-muted-foreground">No option matches.</p>
				))}
			{searchText === "" && groups.length === 1 && showControls(groups[0].controls)}
			{searchText === "" && groups.length > 1 && (
				<Tabs defaultValue={groups[0].name}>
					<TabsList aria-label="Option groups">
						{groups.map((group) => {
							const groupFlags = group.controls.flatMap(getFlags);
							const pickCount = groupFlags.filter((flag) => flag in picks).length;
							const hasError = groupFlags.some((flag) => errors.has(flag));
							return (
								<TabsTab key={group.name} value={group.name} size="sm">
									{group.name}
									{(pickCount > 0 || hasError) && (
										<Tag variant={hasError ? "destructive" : "primary"}>{hasError ? "!" : pickCount}</Tag>
									)}
								</TabsTab>
							);
						})}
					</TabsList>
					{groups.map((group) => (
						<TabsPanel key={group.name} value={group.name}>
							{showControls(group.controls)}
						</TabsPanel>
					))}
				</Tabs>
			)}
		</Card>
	);
}
