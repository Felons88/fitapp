export type Experience = 'beginner' | 'intermediate' | 'advanced';
export type Goal = 'strength' | 'hypertrophy' | 'fat_loss' | 'general';

export interface PlanExerciseSpec {
  exerciseId: string;
  name: string;
  sets: number;
  reps: string;
  requiredEquipment: string;
  muscles: string[];
}

export interface PlanTemplate {
  id: string;
  name: string;
  goal: Goal;
  minDays: number;
  maxDays: number;
  level: Experience;
  days: PlanExerciseSpec[][];
}

export interface GeneratorInput {
  goal: Goal;
  experience: Experience;
  daysPerWeek: number;
  equipment: string[];
}

export interface GeneratedPlan {
  templateId: string;
  name: string;
  warnings: string[];
  days: { label: string; exercises: PlanExerciseSpec[] }[];
}

export function generatePlan(input: GeneratorInput, templates: PlanTemplate[]): GeneratedPlan | { error: string; code: 'no_template' } {
  const warnings: string[] = [];
  const equip = new Set(input.equipment);
  const have = (s: PlanExerciseSpec) => s.requiredEquipment === 'bodyweight' || equip.has(s.requiredEquipment);

  const fits = templates.filter((t) =>
    t.level === input.experience && t.goal === input.goal &&
    input.daysPerWeek >= t.minDays && input.daysPerWeek <= t.maxDays);
  let candidates = fits;
  if (!candidates.length) {
    candidates = templates.filter((t) => input.daysPerWeek >= t.minDays && input.daysPerWeek <= t.maxDays);
    if (candidates.length) warnings.push('no exact goal/level template; adapted nearest match');
  }
  if (!candidates.length) return { error: `no template fits ${input.daysPerWeek} days/week`, code: 'no_template' };

  const scored = candidates.map((t) => {
    const days = t.days.slice(0, input.daysPerWeek);
    const missing = days.flat().filter((s) => !have(s));
    const coverage = days.flat().filter(have).length;
    return { t, missing, coverage };
  }).sort((a, b) => (b.coverage - a.coverage) || (a.missing.length - b.missing.length));

  const best = scored[0]!;
  const days = best.t.days.slice(0, input.daysPerWeek).map((specs, i) => {
    const kept = specs.filter(have);
    const dropped = specs.length - kept.length;
    if (dropped) warnings.push(`day ${i + 1}: ${dropped} exercise(s) dropped — required equipment unavailable`);
    return { label: `Day ${i + 1}`, exercises: kept };
  }).filter((d) => d.exercises.length > 0);

  if (!days.length) return { error: 'equipment covers no exercise in any matching template', code: 'no_template' };
  return { templateId: best.t.id, name: `${best.t.name} — ${input.daysPerWeek} days/week`, warnings, days };
}
