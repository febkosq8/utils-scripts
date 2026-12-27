import FlagText from "@builder/components/FlagText";
import { SWITCHED_ON } from "@builder/helpers/command";
import type { OptionControl } from "@builder/helpers/controls";
import type { Picks, ScriptOption } from "@builder/interfaces/Options";
import { Button, ErrorText, Input, LabelField, MultiDropdown, Select, Switch, Tag } from "@febkosq8/arc";
import { FiPlus, FiX } from "react-icons/fi";

interface OptionFieldProps {
	control: OptionControl;
	picks: Picks;
	errors: Map<string, string>;
	impliedFlags: Map<string, string>;
	onPick: (flag: string, values: string[]) => void;
}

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

/** Default, On and Off, for an option that has a --no- twin. */
function OnOffField({ control, picks, impliedFlags, onPick }: OptionFieldProps) {
	const { option, offOption } = control;
	if (!offOption) return null;

	const isImplied = impliedFlags.has(option.flag);
	const isOn = option.flag in picks || isImplied;
	const isOff = offOption.flag in picks;
	const labelId = `label${option.flag}`;

	const choices = [
		{ label: "Default", active: !isOn && !isOff, pick: () => onPick(isOff ? offOption.flag : option.flag, []) },
		{ label: "On", active: isOn, pick: () => onPick(option.flag, [SWITCHED_ON]) },
		{ label: "Off", active: isOff, pick: () => onPick(offOption.flag, [SWITCHED_ON]) },
	];
	return (
		<>
			<span id={labelId} className={flagStyle}>
				{isOff ? offOption.flag : option.flag}
			</span>
			<Button.Group aria-labelledby={labelId} selectedVariant="primary">
				{choices.map((choice) => (
					<Button
						key={choice.label}
						type="button"
						size="sm"
						variant="ghost"
						aria-pressed={choice.active}
						disabled={isImplied}
						onClick={choice.pick}
					>
						{choice.label}
					</Button>
				))}
			</Button.Group>
		</>
	);
}

function SwitchField({ control, picks, impliedFlags, onPick }: OptionFieldProps) {
	const { flag } = control.option;
	const isImplied = impliedFlags.has(flag);
	return (
		<label className="flex w-fit items-center gap-3">
			<Switch
				checked={flag in picks || isImplied}
				disabled={isImplied}
				onChange={(checked) => onPick(flag, checked ? [SWITCHED_ON] : [])}
				aria-describedby={`about${flag}`}
			/>
			<span className={flagStyle}>{flag}</span>
		</label>
	);
}

function ChoiceControl({ option, values, onChange }: ValueControlProps) {
	const items = (option.choices ?? []).map((choice) => ({ key: choice, label: choice }));
	if (option.repeatable) {
		return (
			<MultiDropdown
				id={option.flag}
				items={items}
				value={values}
				onChange={(pickedItems) => onChange(pickedItems.map((item) => String(item.key)))}
				placeholder="None picked"
			/>
		);
	}
	return (
		<Select
			id={option.flag}
			value={values[0] ?? ""}
			onChange={(value) => onChange([value])}
			data={[{ key: "", label: "Not set" }, ...items]}
		/>
	);
}

interface ValueControlProps {
	option: ScriptOption;
	values: string[];
	invalid: boolean;
	onChange: (values: string[]) => void;
}

/** A text field, or several when the option may be given more than once. */
function TextControl({ option, values, invalid, onChange }: ValueControlProps) {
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
					disabled={shownValues.includes("")}
					onClick={() => onChange([...shownValues, ""])}
				>
					<FiPlus aria-hidden="true" />
					Add another
				</Button>
			)}
		</>
	);
}

function ValueField({ control, picks, errors, onPick }: OptionFieldProps) {
	const { option } = control;
	const ValueControl = option.type === "choice" ? ChoiceControl : TextControl;
	return (
		<>
			<div className="flex items-center gap-2">
				<LabelField
					id={option.flag}
					label={option.flag}
					className="w-fit! min-w-0 [&_label]:truncate [&_label]:font-mono [&_label]:text-sm"
				/>
				{option.required && <Tag>Required</Tag>}
			</div>
			<ValueControl
				option={option}
				values={picks[option.flag] ?? []}
				invalid={errors.has(option.flag)}
				onChange={(values) => onPick(option.flag, values)}
			/>
		</>
	);
}

export default function OptionField(props: OptionFieldProps) {
	const { control, picks, errors, impliedFlags } = props;
	const { option, offOption } = control;
	const shownOption = offOption && offOption.flag in picks ? offOption : option;
	const impliedBy = impliedFlags.get(option.flag);
	const aboutText = [shownOption.description, getDefaultText(option), impliedBy && `Turned on by ${impliedBy}.`]
		.filter(Boolean)
		.join(" ");
	const error = errors.get(option.flag) ?? (offOption && errors.get(offOption.flag));
	const Field = offOption ? OnOffField : option.type === "boolean" ? SwitchField : ValueField;

	return (
		<div className="flex min-w-0 flex-col gap-1.5">
			<Field {...props} />
			<p id={`about${option.flag}`} className="text-sm wrap-break-word text-muted-foreground">
				<FlagText text={aboutText} />
			</p>
			{error && <ErrorText data={error} className="text-sm! whitespace-normal!" />}
		</div>
	);
}
