import { Component, type ReactNode } from "react";

/** Keeps the rest of the page working when an X-ray file has a part that the tab cannot show. */
export default class XrayBoundary extends Component<{ children: ReactNode }, { hasFailed: boolean }> {
	state = { hasFailed: false };

	static getDerivedStateFromError() {
		return { hasFailed: true };
	}

	render() {
		if (!this.state.hasFailed) return this.props.children;
		return <p role="alert">This X-ray cannot be shown, as its file is not in a form that this site knows.</p>;
	}
}
