import { randomUUID } from 'node:crypto';
import type { FastifyReply, FastifyRequest } from 'fastify';
import { generatePlan, type PlanTemplate } from '@repsense/domain';
import type { Ctx } from './routes-extra.js';

const TEMPLATES: PlanTemplate[] = [
  {
    id: 'tpl-full-strength', name: 'Full-Body Strength', goal: 'strength', level: 'beginner',
    minDays: 2, maxDays: 4,
    days: [
      [{ exerciseId: 'squat', name: 'Back squat', sets: 3, reps: '5', requiredEquipment: 'barbell', muscles: ['quads', 'glutes'] },
       { exerciseId: 'bench', name: 'Bench press', sets: 3, reps: '5', requiredEquipment: 'barbell', muscles: ['chest'] },
       { exerciseId: 'pushup', name: 'Push-up', sets: 3, reps: 'AMRAP', requiredEquipment: 'bodyweight', muscles: ['chest', 'triceps'] }],
      [{ exerciseId: 'deadlift', name: 'Deadlift', sets: 3, reps: '5', requiredEquipment: 'barbell', muscles: ['back', 'glutes'] },
       { exerciseId: 'db-row', name: 'Dumbbell row', sets: 3, reps: '8', requiredEquipment: 'dumbbell', muscles: ['back'] }],
      [{ exerciseId: 'ohp', name: 'Overhead press', sets: 3, reps: '5', requiredEquipment: 'barbell', muscles: ['delts'] },
       { exerciseId: 'plank', name: 'Plank', sets: 3, reps: '30s', requiredEquipment: 'bodyweight', muscles: ['core'] }],
      [{ exerciseId: 'lunge', name: 'Lunge', sets: 3, reps: '10', requiredEquipment: 'bodyweight', muscles: ['quads', 'glutes'] }],
    ],
  },
  {
    id: 'tpl-bw-start', name: 'Bodyweight Starter', goal: 'general', level: 'beginner',
    minDays: 2, maxDays: 6,
    days: [
      [{ exerciseId: 'pushup', name: 'Push-up', sets: 3, reps: 'AMRAP', requiredEquipment: 'bodyweight', muscles: ['chest'] },
       { exerciseId: 'air-squat', name: 'Air squat', sets: 3, reps: '15', requiredEquipment: 'bodyweight', muscles: ['quads'] }],
      [{ exerciseId: 'plank', name: 'Plank', sets: 3, reps: '30s', requiredEquipment: 'bodyweight', muscles: ['core'] },
       { exerciseId: 'lunge', name: 'Lunge', sets: 3, reps: '10', requiredEquipment: 'bodyweight', muscles: ['quads', 'glutes'] }],
      [{ exerciseId: 'burpee', name: 'Burpee', sets: 3, reps: '8', requiredEquipment: 'bodyweight', muscles: ['full body'] }],
    ],
  },
];

export function registerGenerateRoutes(ctx: Ctx): void {
  const { app, authenticate, wrap } = ctx;

  app.post('/v1/plans/generate', async (req: FastifyRequest, reply: FastifyReply) => {
    await authenticate(req);
    const b = (req.body ?? {}) as Record<string, unknown>;
    const goal = String(b.goal ?? 'general');
    const experience = String(b.experience ?? 'beginner');
    const daysPerWeek = Number(b.days_per_week);
    const equipment = Array.isArray(b.equipment) ? b.equipment.map(String) : [];
    if (!['strength', 'hypertrophy', 'fat_loss', 'general'].includes(goal) ||
        !['beginner', 'intermediate', 'advanced'].includes(experience) ||
        !Number.isInteger(daysPerWeek) || daysPerWeek < 1 || daysPerWeek > 7) {
      return reply.code(422).send({ type: 'about:blank', title: 'invalid_input', status: 422, detail: 'goal/experience/days_per_week invalid' });
    }
    const out = generatePlan({ goal: goal as never, experience: experience as never, daysPerWeek, equipment }, TEMPLATES);
    if ('error' in out) return reply.code(422).send({ type: 'about:blank', title: 'generation_failed', status: 422, detail: out.error });
    return wrap(req, {
      draft_id: randomUUID(),
      name: out.name,
      template_id: out.templateId,
      warnings: out.warnings,
      days: out.days,
      source: 'template',
    }, 0);
  });
}
