import { PillLink, ThemeSwitcher } from "@febkosq8/arc";
import { FaGithub } from "react-icons/fa6";
import { Link } from "react-router-dom";

export default function Header() {
	return (
		<header className="sticky top-0 z-40 w-full border-b border-border bg-background/90 backdrop-blur">
			<div className="mx-auto flex min-h-16 max-w-6xl items-center justify-between gap-2 px-3 py-2 sm:px-6">
				<Link
					to="/"
					className="flex items-center gap-2 rounded-md text-base font-bold tracking-tight whitespace-nowrap focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none sm:text-xl"
				>
					<img src="./logo.svg" alt="" className="size-8" />
					utils-scripts builder
				</Link>
				<div className="flex shrink-0 items-center gap-1">
					<PillLink
						href="https://github.com/febkosq8/utils-scripts"
						target="_blank"
						rel="noopener noreferrer"
						aria-label="utils-scripts on GitHub (opens in a new tab)"
					>
						<FaGithub aria-hidden="true" />
						<span className="hidden sm:inline">GitHub</span>
					</PillLink>
					<ThemeSwitcher variant="toggle" />
				</div>
			</div>
		</header>
	);
}
