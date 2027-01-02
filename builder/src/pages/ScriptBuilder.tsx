import CommandCard from "@builder/components/CommandCard";
import Notice from "@builder/components/Notice";
import OptionsCard from "@builder/components/OptionsCard";
import ScriptTags from "@builder/components/ScriptTags";
import VersionTag from "@builder/components/VersionTag";
import XrayBoundary from "@builder/components/XrayBoundary";
import XrayView from "@builder/components/XrayView";
import {
	getActivePicks,
	getEmptyGroup,
	getEmptyRequiredFlags,
	getErrors,
	isInteractiveSearch,
	picksFromSearch,
	picksToSearch,
	setPick,
} from "@builder/helpers/command";
import { addXrayView, getXray, hasXray, isXraySearch } from "@builder/helpers/xray";
import type { Script, ScriptFolder } from "@builder/interfaces/Options";
import { Button, GridLoader, Tabs, TabsList, TabsPanel, TabsTab } from "@febkosq8/arc";
import { cx } from "@rinzai/zen";
import { Suspense, useEffect, useRef, useState } from "react";
import { flushSync } from "react-dom";
import { FiArrowLeft, FiLink } from "react-icons/fi";
import { Link, useSearchParams } from "react-router-dom";

// Browsers limit how often a page may change its address, so it waits for a pause in the typing.
const ADDRESS_DELAY_MS = 300;

export default function ScriptBuilder({ folder, script }: { folder: ScriptFolder; script: Script }) {
	const [searchParams, setSearchParams] = useSearchParams();
	const addressSearch = searchParams.toString();
	const knownSearch = useRef(addressSearch);
	const [picks, setPicks] = useState(() => picksFromSearch(script, addressSearch));
	const [filledByLink, setFilledByLink] = useState(Object.keys(picks).length > 0);
	const [isInteractive, setIsInteractive] = useState(() => isInteractiveSearch(script, addressSearch));
	const canXray = hasXray(folder, script);
	const [isXrayOpen, setIsXrayOpen] = useState(canXray && isXraySearch(addressSearch));

	// Another link to this script was opened in the same tab.
	useEffect(() => {
		if (addressSearch === knownSearch.current) return;
		knownSearch.current = addressSearch;
		const linkPicks = picksFromSearch(script, addressSearch);
		setPicks(linkPicks);
		setFilledByLink(Object.keys(linkPicks).length > 0);
		setIsInteractive(isInteractiveSearch(script, addressSearch));
		setIsXrayOpen(canXray && isXraySearch(addressSearch));
	}, [addressSearch, canXray, script]);

	// In interactive mode the picks stay on the page, for when the user goes back to them, but nothing uses them.
	const activePicks = isInteractive ? {} : getActivePicks(script, picks);
	const picksSearch = isInteractive ? "" : picksToSearch(script, activePicks);
	const newSearch = isXrayOpen ? addXrayView(picksSearch) : picksSearch;

	useEffect(() => {
		if (newSearch === knownSearch.current) return;
		const timer = setTimeout(() => {
			knownSearch.current = newSearch;
			setSearchParams(newSearch, { replace: true });
		}, ADDRESS_DELAY_MS);
		return () => clearTimeout(timer);
	}, [newSearch, setSearchParams]);

	const errors = getErrors(script, activePicks);
	const emptyRequiredFlags = isInteractive ? [] : getEmptyRequiredFlags(script, activePicks);
	const emptyGroup = isInteractive ? undefined : getEmptyGroup(script, activePicks);
	const showOptions = !isInteractive && script.options.length > 0;

	/** Opens the Command tab from a button inside the X-ray, which is gone after that, so the focus goes to the tab. */
	const goToCommand = () => {
		flushSync(() => {
			setIsXrayOpen(false);
			setIsInteractive(false);
		});
		document.querySelector<HTMLElement>("[role=tab][aria-selected=true]")?.focus();
	};

	const commandView = (
		<div className="flex flex-col gap-4">
			{script.interactive && (
				<div className="flex flex-col gap-2">
					<Button.Group aria-label="How to choose the settings" selectedVariant="primary">
						{[true, false].map((interactiveChoice) => (
							<Button
								key={String(interactiveChoice)}
								type="button"
								variant="ghost"
								// The group cuts off a ring around a button, so it goes inside.
								className="focus-visible:ring-foreground! focus-visible:ring-offset-0! focus-visible:ring-inset!"
								aria-pressed={isInteractive === interactiveChoice}
								onClick={() => setIsInteractive(interactiveChoice)}
							>
								{interactiveChoice ? "Interactive" : "Pick options"}
							</Button>
						))}
					</Button.Group>
					<p className="text-sm text-muted-foreground">
						{isInteractive
							? "The script asks for each setting it needs in the terminal."
							: "You pick the options here, and they go in the command."}
					</p>
				</div>
			)}
			{filledByLink && !isInteractive && (
				<Notice variant="info" icon={FiLink} title="The link filled in these options">
					<p>Check the command before you run it.</p>
				</Notice>
			)}
			<div className={cx("grid items-start gap-4", showOptions && "lg:grid-cols-[minmax(0,1fr)_24rem]")}>
				{showOptions && (
					<OptionsCard
						script={script}
						picks={picks}
						activePicks={activePicks}
						errors={errors}
						emptyRequiredFlags={emptyRequiredFlags}
						emptyGroup={emptyGroup}
						onPick={(flag, values) => setPicks((currentPicks) => setPick(script, currentPicks, flag, values))}
					/>
				)}
				<div className="min-w-0 lg:sticky lg:top-20 lg:max-h-[calc(100dvh-6rem)] lg:overflow-y-auto">
					<CommandCard
						folder={folder}
						script={script}
						picks={activePicks}
						search={picksSearch}
						isInteractive={isInteractive}
						errors={errors}
						emptyRequiredFlags={emptyRequiredFlags}
						emptyGroup={emptyGroup}
						canReset={Object.keys(picks).length > 0}
						onReset={() => setPicks({})}
					/>
				</div>
			</div>
		</div>
	);

	return (
		<div className="flex flex-col gap-4">
			<Link
				to="/"
				className="flex w-fit items-center gap-1 rounded-md text-sm text-muted-foreground hover:text-primary focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none"
			>
				<FiArrowLeft aria-hidden="true" />
				All scripts
			</Link>
			<div className="flex flex-col gap-2">
				<div className="flex items-center justify-between gap-2">
					<h1 className="typography-heading-3">{script.name}</h1>
					<VersionTag script={script} />
				</div>
				<p className="text-muted-foreground">{script.description}</p>
				<ScriptTags script={script} />
			</div>
			{canXray ? (
				<Tabs
					value={isXrayOpen ? "xray" : "command"}
					onValueChange={(view) => setIsXrayOpen(view === "xray")}
					className="min-w-0"
				>
					<TabsList aria-label="Views of this script">
						<TabsTab value="command">Command</TabsTab>
						<TabsTab value="xray">X-ray</TabsTab>
					</TabsList>
					<TabsPanel value="command">{commandView}</TabsPanel>
					<TabsPanel value="xray">
						<Suspense
							fallback={
								<div className="flex justify-center py-16">
									<GridLoader size={64} symbols={[]} label="Loading the X-ray" />
								</div>
							}
						>
							{isXrayOpen && (
								<XrayBoundary>
									<XrayView
										folder={folder}
										script={script}
										picks={activePicks}
										search={picksSearch}
										loading={getXray(folder, script)}
										onChangeCommand={goToCommand}
									/>
								</XrayBoundary>
							)}
						</Suspense>
					</TabsPanel>
				</Tabs>
			) : (
				commandView
			)}
		</div>
	);
}
