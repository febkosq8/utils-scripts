import CommandCard from "@builder/components/CommandCard";
import Notice from "@builder/components/Notice";
import OptionsCard from "@builder/components/OptionsCard";
import ScriptTags from "@builder/components/ScriptTags";
import VersionTag from "@builder/components/VersionTag";
import {
	getActivePicks,
	getEmptyGroup,
	getEmptyRequiredFlags,
	getErrors,
	picksFromSearch,
	picksToSearch,
	setPick,
} from "@builder/helpers/command";
import type { Script, ScriptFolder } from "@builder/interfaces/Options";
import { cx } from "@rinzai/zen";
import { useEffect, useRef, useState } from "react";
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

	// Another link to this script was opened in the same tab.
	useEffect(() => {
		if (addressSearch === knownSearch.current) return;
		knownSearch.current = addressSearch;
		setPicks(picksFromSearch(script, addressSearch));
		setFilledByLink(addressSearch !== "");
	}, [addressSearch, script]);

	const activePicks = getActivePicks(script, picks);
	const newSearch = picksToSearch(script, activePicks);

	useEffect(() => {
		if (newSearch === knownSearch.current) return;
		const timer = setTimeout(() => {
			knownSearch.current = newSearch;
			setSearchParams(newSearch, { replace: true });
		}, ADDRESS_DELAY_MS);
		return () => clearTimeout(timer);
	}, [newSearch, setSearchParams]);

	const errors = getErrors(script, activePicks);
	const emptyRequiredFlags = getEmptyRequiredFlags(script, activePicks);
	const emptyGroup = getEmptyGroup(script, activePicks);
	const hasOptions = script.options.length > 0;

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
			{filledByLink && (
				<Notice variant="info" icon={FiLink} title="The link filled in these options">
					<p>Check the command before you run it.</p>
				</Notice>
			)}
			<div className={cx("grid items-start gap-4", hasOptions && "lg:grid-cols-[minmax(0,1fr)_24rem]")}>
				{hasOptions && (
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
}
