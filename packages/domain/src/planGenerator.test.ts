import { describe, it, expect } from 'vitest';
import { generatePlan, type PlanTemplate } from './planGenerator.js';

const T: PlanTemplate[] = [
  { id: 'full-a', name: 'Full Body A', goal: 'strength', minDays: 2, maxDays: 4, level: 'beginner', days: [
    [{ exerciseId: 'sq', name: 'Squat', sets: 3, reps: '5', requiredEquipment: 'barbell', muscles: ['legs'] },
     { exerciseId: 'bp', name: 'Bench', sets: 3, reps: '5', requiredEquipment: 'barbell', muscles: ['chest'] },
     { exerciseId: 'pu', name: 'Push-up', sets: 3, reps: 'AMRAP', requiredEquipment: 'bodyweight', muscles: ['chest'] }],
    [{ exerciseId: 'dl', name: 'Deadlift', sets: 3, reps: '5', requiredEquipment: 'barbell', muscles: ['back'] },
     { exerciseId: 'rw', name: 'Row', sets: 3, reps: '8', requiredEquipment: 'dumbbell', muscles: ['back'] }],
    [{ exerciseId: 'oh', name: 'Press', sets: 3, reps: '5', requiredEquipment: 'barbell', muscles: ['delts'] }],
  ]},
  { id: 'bw-a', name: 'Bodyweight Start', goal: 'strength', minDays: 2, maxDays: 6, level: 'beginner', days: [
    [{ exerciseId: 'pu', name: 'Push-up', sets: 3, reps: 'AMRAP', requiredEquipment: 'bodyweight', muscles: ['chest'] },
     { exerciseId: 'sq2', name: 'Air squat', sets: 3, reps: '15', requiredEquipment: 'bodyweight', muscles: ['legs'] }],
    [{ exerciseId: 'pl', name: 'Plank', sets: 3, reps: '30s', requiredEquipment: 'bodyweight', muscles: ['core'] }],
  ]},
];

describe('generatePlan (F11)', () => {
  it('picks matching template, drops exercises missing equipment with a warning', () => {
    const p = generatePlan({ goal: 'strength', experience: 'beginner', daysPerWeek: 3, equipment: ['barbell'] }, T);
    if ('error' in p) throw new Error(p.error);
    expect(p.templateId).toBe('full-a'); // more covered exercises than the bodyweight template
    expect(p.warnings.some((w) => w.includes('dropped'))).toBe(true);
    expect(p.days.flatMap((d) => d.exercises.map((e) => e.exerciseId))).toContain('pu');
  });
  it('selects bodyweight template when no equipment at all', () => {
    const p = generatePlan({ goal: 'strength', experience: 'beginner', daysPerWeek: 2, equipment: [] }, T);
    if ('error' in p) throw new Error(p.error);
    expect(p.templateId).toBe('bw-a');
    expect(p.days.flatMap((d) => d.exercises).every((e) => e.requiredEquipment === 'bodyweight')).toBe(true);
  });
  it('falls back to a near match with warning when goal mismatches', () => {
    const p = generatePlan({ goal: 'hypertrophy', experience: 'beginner', daysPerWeek: 3, equipment: [] }, T);
    if ('error' in p) throw new Error(p.error);
    expect(p.warnings.some((w) => w.includes('adapted'))).toBe(true);
  });
  it('returns no_template for unsupported days/week', () => {
    const p = generatePlan({ goal: 'strength', experience: 'beginner', daysPerWeek: 7, equipment: [] }, T);
    expect('error' in p && p.code === 'no_template').toBe(true);
  });
  it('empty days are omitted', () => {
    const p = generatePlan({ goal: 'strength', experience: 'beginner', daysPerWeek: 3, equipment: ['bodyweight-x'].concat([]) }, T);
    if ('error' in p) throw new Error(p.error);
    expect(p.days.every((d) => d.exercises.length > 0)).toBe(true);
  });
});
