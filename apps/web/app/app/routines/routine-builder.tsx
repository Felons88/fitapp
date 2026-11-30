"use client";

import { useState, useTransition } from "react";
import {
  parseRoutineInput,
  ROUTINE_MAX_EXERCISES,
  ROUTINE_NAME_MAX,
  ROUTINE_REPS_MAX,
  ROUTINE_REST_MAX_SECONDS,
  ROUTINE_SETS_MAX,
  type ExerciseSummary,
  type Routine,
  type RoutineExercisePatch,
} from "@/lib/api";
import { createRoutine, updateRoutine, type ActionError, type ActionResult } from "./actions";

const inputClass =
  "w-full rounded-lg border border-white/15 bg-background px-3 py-2 text-sm text-foreground placeholder:text-muted/50 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:opacity-50";
const primaryBtn =
  "rounded-xl bg-lime px-4 py-2 text-sm font-bold text-background transition-opacity hover:opacity-90 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";
const ghostBtn =
  "rounded-xl border border-white/15 px-4 py-2 text-sm font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-50";
const miniBtn =
  "rounded-lg border border-white/15 px-2 py-1 text-xs font-bold text-muted transition-colors hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-lime disabled:cursor-not-allowed disabled:opacity-40";

export function ErrorNote({ error }: { error: ActionError }) {
  return (
    <p role="alert" className="mt-3 rounded-xl border border-red-400/30 bg-red-400/10 px-4 py-2 text-sm text-red-200">
      {error.message}
      {error.conflict ? " — the latest version was loaded above; check it and try again." : ""}
    </p>
  );
}

/** Local draft of one exercise row — numeric fields stay strings until submit. */
type RowDraft = {
  key: string;
  /** Existing routine_exercises row id, kept on edit so the PATCH can reuse it. */
  id?: string;
  exercise_id: string;
  target_sets: string;
  rep_min: string;
  rep_max: string;
  rest_seconds: string;
};

function blankRow(): RowDraft {
  return { key: crypto.randomUUID(), exercise_id: "", target_sets: "3", rep_min: "8", rep_max: "12", rest_seconds: "90" };
}

function rowsFromRoutine(routine: Routine): RowDraft[] {
  return [...routine.exercises]
    .sort((a, b) => a.position - b.position)
    .map((e) => ({
      key: e.id,
      id: e.id,
      exercise_id: e.exercise_id,
      target_sets: String(e.target_sets),
      rep_min: String(e.rep_min),
      rep_max: String(e.rep_max),
      rest_seconds: String(e.rest_seconds),
    }));
}

/** Runs the same client-side validation the API contract enforces before the server action runs. */
function draftToRoutineInput(name: string, rows: RowDraft[]) {
  return parseRoutineInput({
    name,
    exercises: rows.map((r) => ({
      ...(r.id ? { id: r.id } : {}),
      exercise_id: r.exercise_id,
      target_sets: r.target_sets,
      rep_min: r.rep_min,
      rep_max: r.rep_max,
      rest_seconds: r.rest_seconds,
    })),
  });
}

function NumField({
  id,
  label,
  value,
  min,
  max,
  disabled,
  onChange,
}: {
  id: string;
  label: string;
  value: string;
  min: number;
  max: number;
  disabled: boolean;
  onChange: (v: string) => void;
}) {
  return (
    <div>
      <label htmlFor={id} className="mb-1 block text-xs font-bold text-muted">
        {label}
      </label>
      <input
        id={id}
        type="number"
        inputMode="numeric"
        min={min}
        max={max}
        step={1}
        value={value}
        disabled={disabled}
        onChange={(e) => onChange(e.target.value)}
        className={inputClass}
      />
    </div>
  );
}

/**
 * Ordered exercise rows for the routine builder. Position is the list order —
 * matching the API, which stores the array index as `position`.
 */
function ExerciseRowsEditor({
  rows,
  onChange,
  exercises,
  disabled,
}: {
  rows: RowDraft[];
  onChange: (rows: RowDraft[]) => void;
  exercises: ExerciseSummary[];
  disabled: boolean;
}) {
  const update = (key: string, field: keyof RowDraft, value: string) =>
    onChange(rows.map((r) => (r.key === key ? { ...r, [field]: value } : r)));
  const move = (index: number, delta: number) => {
    const next = [...rows];
    const [row] = next.splice(index, 1);
    if (!row) return;
    next.splice(index + delta, 0, row);
    onChange(next);
  };
  const remove = (key: string) => onChange(rows.filter((r) => r.key !== key));
  const add = () => onChange([...rows, blankRow()]);

  return (
    <div className="flex flex-col gap-2">
      <ol className="flex flex-col gap-2">
        {rows.map((row, i) => (
          <li key={row.key} className="rounded-xl border border-white/10 bg-background/40 p-3">
            <div className="flex items-start gap-2">
              <span aria-hidden className="mt-8 w-5 shrink-0 text-center text-xs font-bold text-muted">
                {i + 1}
              </span>
              <div className="grid min-w-0 flex-1 grid-cols-2 gap-3 lg:grid-cols-[minmax(0,1fr)_repeat(4,5rem)]">
                <div className="col-span-2 lg:col-span-1">
                  <label htmlFor={`exercise-${row.key}`} className="mb-1 block text-xs font-bold text-muted">
                    Exercise
                  </label>
                  <select
                    id={`exercise-${row.key}`}
                    value={row.exercise_id}
                    disabled={disabled}
                    onChange={(e) => update(row.key, "exercise_id", e.target.value)}
                    className={inputClass}
                  >
                    <option value="">Pick an exercise…</option>
                    {exercises.map((ex) => (
                      <option key={ex.id} value={ex.id}>
                        {ex.name}
                      </option>
                    ))}
                  </select>
                </div>
                <NumField
                  id={`sets-${row.key}`}
                  label="Sets"
                  value={row.target_sets}
                  min={1}
                  max={ROUTINE_SETS_MAX}
                  disabled={disabled}
                  onChange={(v) => update(row.key, "target_sets", v)}
                />
                <NumField
                  id={`rep-min-${row.key}`}
                  label="Min reps"
                  value={row.rep_min}
                  min={1}
                  max={ROUTINE_REPS_MAX}
                  disabled={disabled}
                  onChange={(v) => update(row.key, "rep_min", v)}
                />
                <NumField
                  id={`rep-max-${row.key}`}
                  label="Max reps"
                  value={row.rep_max}
                  min={1}
                  max={ROUTINE_REPS_MAX}
                  disabled={disabled}
                  onChange={(v) => update(row.key, "rep_max", v)}
                />
                <NumField
                  id={`rest-${row.key}`}
                  label="Rest (s)"
                  value={row.rest_seconds}
                  min={0}
                  max={ROUTINE_REST_MAX_SECONDS}
                  disabled={disabled}
                  onChange={(v) => update(row.key, "rest_seconds", v)}
                />
              </div>
            </div>
            <div className="mt-2 flex items-center gap-1 pl-7">
              <button
                type="button"
                onClick={() => move(i, -1)}
                disabled={disabled || i === 0}
                aria-label={`Move exercise ${i + 1} up`}
                className={miniBtn}
              >
                ↑
              </button>
              <button
                type="button"
                onClick={() => move(i, 1)}
                disabled={disabled || i === rows.length - 1}
                aria-label={`Move exercise ${i + 1} down`}
                className={miniBtn}
              >
                ↓
              </button>
              <button type="button" onClick={() => remove(row.key)} disabled={disabled} className={miniBtn}>
                Remove
              </button>
            </div>
          </li>
        ))}
      </ol>
      {rows.length === 0 && <p className="text-xs text-muted">No exercises yet — add one below or save an empty routine.</p>}
      {rows.length < ROUTINE_MAX_EXERCISES && (
        <div>
          <button type="button" onClick={add} disabled={disabled} className={ghostBtn}>
            + Add exercise
          </button>
        </div>
      )}
    </div>
  );
}

type BuilderProps =
  | { mode: "create"; exercises: ExerciseSummary[] }
  | { mode: "edit"; exercises: ExerciseSummary[]; routine: Routine; onClose: () => void };

/**
 * The routine builder form, shared by create and inline edit. Validation runs
 * client-side first (same rules as the API contract — including rep_max >=
 * rep_min), then the server action re-validates and calls the API. Errors from
 * the API are shown verbatim; on success the action's refresh() reloads the list.
 */
export function RoutineBuilderForm(props: BuilderProps) {
  const editing = props.mode === "edit";
  const [name, setName] = useState(editing ? props.routine.name : "");
  const [rows, setRows] = useState<RowDraft[]>(() => (editing ? rowsFromRoutine(props.routine) : [blankRow()]));
  const [error, setError] = useState<ActionError | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  const submit = (e: React.FormEvent<HTMLFormElement>) => {
    e.preventDefault();
    setError(null);
    setNotice(null);
    const checked = draftToRoutineInput(name, rows);
    if (!checked.ok) {
      setError({ status: 422, code: "validation_failed", message: checked.message, conflict: false });
      return;
    }
    const input: { name: string; exercises: RoutineExercisePatch[] } = checked.value;
    startTransition(async () => {
      let res: ActionResult<Routine>;
      if (props.mode === "edit") {
        res = await updateRoutine({ id: props.routine.id, version: props.routine.version, name: input.name, exercises: input.exercises });
      } else {
        res = await createRoutine(input);
      }
      if (res.ok) {
        if (props.mode === "edit") {
          props.onClose();
        } else {
          setNotice(`Routine “${res.value.name}” saved.`);
          setName("");
          setRows([blankRow()]);
        }
      } else {
        setError(res.error);
      }
    });
  };

  return (
    <form onSubmit={submit} className="flex flex-col gap-4">
      <div>
        <label htmlFor={editing ? `routine-name-${props.routine.id}` : "routine-name"} className="mb-1 block text-xs font-bold text-muted">
          Routine name
        </label>
        <input
          id={editing ? `routine-name-${props.routine.id}` : "routine-name"}
          value={name}
          onChange={(e) => setName(e.target.value)}
          required
          maxLength={ROUTINE_NAME_MAX}
          placeholder="e.g. Push day"
          disabled={pending}
          className={inputClass}
        />
      </div>

      <ExerciseRowsEditor rows={rows} onChange={setRows} exercises={props.exercises} disabled={pending} />

      <div className="flex items-center gap-2">
        <button type="submit" disabled={pending} className={primaryBtn}>
          {pending ? "Saving…" : editing ? "Save changes" : "Save routine"}
        </button>
        {editing && (
          <button type="button" onClick={props.onClose} disabled={pending} className={ghostBtn}>
            Cancel
          </button>
        )}
      </div>

      {notice && (
        <p aria-live="polite" className="rounded-xl border border-lime/30 bg-lime/10 px-4 py-2 text-sm text-lime">
          {notice}
        </p>
      )}
      {error && <ErrorNote error={error} />}
    </form>
  );
}
