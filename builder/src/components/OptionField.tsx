import FlagText from "@builder/components/FlagText";
import PopoverTag from "@builder/components/PopoverTag";
import { getBlockers, isOnByDefault, isRequired, SWITCHED_ON } from "@builder/helpers/command";
import type { OptionControl } from "@builder/helpers/controls";
import type { Picks, Script, ScriptOption } from "@builder/interfaces/Options";
import { Button, ErrorText, Input, LabelField, MultiDropdown, Select, Switch, Tag } from "@febkosq8/arc";
import type { ReactNode } from "react";
import { FiAlertTriangle, FiPlus, FiX, FiXCircle } from "react-icons/fi";

interface OptionFieldProps {
	script: Script;
	control: OptionControl;
	picks: Picks;
	/** The picks that are in the command. */
	activePicks: Picks;
	errors: Map<string, string>;
	onPick: (flag: string, values: string[]) => void;
}

interface FieldProps extends OptionFieldProps {
	disabled: boolean;
	/** Shown next to the name of the option. */
	tags: ReactNode;
}

const headingStyle = "flex flex-wrap items-center gap-2";
const flagStyle = "font-mono text-sm font-bold wrap-anywhere";
const noDefaultTexts = ["none", "not used"];

/** The default in words, unless the description tells it already. */
function getDefaultText(option: ScriptOption): string | null {
	if (/\bdefault\b|already on/i.test(option.description)) return null;
	if (option.default === true) return "On by default.";
	if (option.default === undefined || option.default === false) return null;
	if (noDefaultTexts.includes(String(option.default))) return null;
	return `Default: ${option.default}.`;
}

/** On and Off, for an option that has a --no- twin. The default is selected until the user picks one. */
function OnOffField({ script, control, activePicks, disabled, tags, onPick }: FieldProps) {
	const { option, offOption } = control;
	if (!offOption) return null;

	const isOff = offOption.flag in activePicks;
	const isDefaultOn = isOnByDefault(script, activePicks, option);
	const isOn = !isOff && (option.flag in activePicks || isDefaultOn);
	const labelId = `label${option.flag}`;

	const choices = [
		{ label: "On", flag: option.flag, active: isOn, isDefault: isDefaultOn },
		{ label: "Off", flag: offOption.flag, active: !isOn, isDefault: !isDefaultOn },
	];
	return (
		<>
			<div className={headingStyle}>
				<span id={labelId} className={flagStyle}>
					{isOff ? offOption.flag : option.flag}
				</span>
				{tags}
			</div>
			<Button.Group aria-labelledby={labelId} selectedVariant="primary">
				{choices.map((choice) => (
					<Button
						key={choice.label}
						type="button"
						size="sm"
						variant="ghost"
						aria-pressed={choice.active}
						disabled={disabled}
						// A second click takes the option out of the command again.
						onClick={() => onPick(choice.flag, choice.flag in activePicks ? [] : [SWITCHED_ON])}
					>
						{choice.isDefault ? `${choice.label} (default)` : choice.label}
					</Button>
				))}
			</Button.Group>
		</>
	);
}

function SwitchField({ control, activePicks, disabled, tags, onPick }: FieldProps) {
	const { flag } = control.option;
	return (
		<div className={headingStyle}>
			<label className="flex w-fit items-center gap-2">
				{/* The switch of arc has only one size. */}
				<span className="flex shrink-0 [zoom:0.7]">
					<Switch
						checked={flag in activePicks}
						disabled={disabled}
						onChange={(checked) => onPick(flag, checked ? [SWITCHED_ON] : [])}
						aria-describedby={`about${flag}`}
					/>
				</span>
				<span className={flagStyle}>{flag}</span>
			</label>
			{tags}
		</div>
	);
}

function ChoiceControl({ option, values, disabled, onChange }: ValueControlProps) {
	const items = (option.choices ?? []).map((choice) => ({ key: choice, label: choice }));
	if (option.repeatable) {
		return (
			<MultiDropdown
				id={option.flag}
				items={items}
				value={values}
				onChange={(pickedItems) => onChange(pickedItems.map((item) => String(item.key)))}
				placeholder="None picked"
				disabled={disabled}
			/>
		);
	}
	return (
		<Select
			id={option.flag}
			value={values[0] ?? ""}
			onChange={(value) => onChange([value])}
			data={[{ key: "", label: "Not set" }, ...items]}
			disabled={disabled}
		/>
	);
}

interface ValueControlProps {
	option: ScriptOption;
	values: string[];
	invalid: boolean;
	disabled: boolean;
	onChange: (values: string[]) => void;
}

/** A text field, or several when the option may be given more than once. */
function TextControl({ option, values, invalid, disabled, onChange }: ValueControlProps) {
	const shownValues = values.length > 0 ? values : [""];
	const placeholder = option.example ?? option.valueName;
	return (
		<>
			{shownValues.map((value, index) => (
				<div key={index} className="flex items-center gap-1">
					<Input
						id={index === 0 ? option.flag : undefined}
						aria-label={index === 0 ? undefined : `${option.flag} ${index + 1}`}
						aria-describedby={`about${option.flag}`}
						aria-invalid={invalid}
						disabled={disabled}
						className="min-w-0 flex-1"
						value={value}
						inputMode={option.type === "number" ? "numeric" : undefined}
						placeholder={placeholder}
						autoCapitalize="none"
						spellCheck={false}
						onChange={(event) => onChange(shownValues.with(index, event.target.value))}
					/>
					{shownValues.length > 1 && (
						<Button
							type="button"
							variant="ghost"
							size="icon-sm"
							aria-label={`Remove ${option.flag} ${index + 1}`}
							disabled={disabled}
							onClick={() => onChange(shownValues.toSpliced(index, 1))}
						>
							<FiX aria-hidden="true" />
						</Button>
					)}
				</div>
			))}
			{option.repeatable && (
				<Button
					type="button"
					variant="ghost"
					size="xs"
					className="w-fit gap-1"
					disabled={disabled || shownValues.includes("")}
					onClick={() => onChange([...shownValues, ""])}
				>
					<FiPlus aria-hidden="true" />
					Add another
				</Button>
			)}
		</>
	);
}

function ValueField({ script, control, picks, activePicks, errors, disabled, tags, onPick }: FieldProps) {
	const { option } = control;
	const ValueControl = option.type === "choice" ? ChoiceControl : TextControl;
	return (
		<>
			<div className={headingStyle}>
				<LabelField
					id={option.flag}
					label={option.flag}
					className="w-fit! min-w-0 [&_label]:font-mono [&_label]:text-sm [&_label]:leading-5! [&_label]:wrap-anywhere"
				/>
				{isRequired(script, activePicks, option) && <Tag>Required</Tag>}
				{tags}
			</div>
			<ValueControl
				option={option}
				values={picks[option.flag] ?? []}
				invalid={errors.has(option.flag)}
				disabled={disabled}
				onChange={(values) => onPick(option.flag, values)}
			/>
		</>
	);
}

export default function OptionField(props: OptionFieldProps) {
	const { script, control, activePicks, errors } = props;
	const { option, offOption } = control;
	const shownOption = offOption && offOption.flag in activePicks ? offOption : option;
	const risk = option.warning ?? offOption?.warning;
	const blockers = getBlockers(script, activePicks, option);
	const aboutText = [shownOption.description, getDefaultText(option)].filter(Boolean).join("\n");
	const error = errors.get(option.flag) ?? (offOption && errors.get(offOption.flag));
	const Field = offOption ? OnOffField : option.type === "boolean" ? SwitchField : ValueField;

	return (
		<div className="flex min-w-0 flex-col gap-1.5">
			<Field
				{...props}
				disabled={blockers.length > 0}
				tags={
					<>
						{risk && (
							<PopoverTag variant="warning" label={`Risk of ${option.flag}`} help={risk}>
								<FiAlertTriangle aria-hidden="true" className="size-3" />
							</PopoverTag>
						)}
						{blockers.map((blocker) => (
							<PopoverTag key={blocker.label} variant="outline" help={blocker.help}>
								{blocker.label}
							</PopoverTag>
						))}
					</>
				}
			/>
			<p id={`about${option.flag}`} className="text-sm wrap-break-word whitespace-pre-line text-muted-foreground">
				<FlagText text={aboutText} />
			</p>
			{error && (
				<div className="flex gap-1.5 text-destructive">
					<FiXCircle aria-hidden="true" className="mt-0.5 size-4 shrink-0" />
					<ErrorText data={error} className="min-w-0 text-sm! wrap-anywhere whitespace-pre-line!" />
				</div>
			)}
		</div>
	);
}
