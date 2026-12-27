import FlagText from "@builder/components/FlagText";
import { PreviewCard, Tag, type TagProps } from "@febkosq8/arc";

interface PopoverTagProps extends Pick<TagProps, "variant" | "children"> {
	/** Shown after a click. */
	help: string;
	/** For a tag that is only an icon. */
	label?: string;
}

/** A small tag next to the name of an option. A click tells more. */
export default function PopoverTag({ variant, help, label, children }: PopoverTagProps) {
	return (
		<PreviewCard
			trigger="click"
			align="start"
			className="w-64 max-w-[calc(100vw-2rem)] text-sm"
			cardContent={<FlagText text={help} />}
			triggerRender={
				<button
					type="button"
					aria-label={label}
					title={label}
					className="flex cursor-pointer rounded-full hover:ring-2 hover:ring-ring focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none"
				/>
			}
		>
			{/* Smaller than the smallest size of the tag. */}
			<Tag variant={variant} className="flex h-4.5 items-center px-1.5! py-0! text-[0.625rem]! leading-4! font-medium!">
				{children}
			</Tag>
		</PreviewCard>
	);
}
