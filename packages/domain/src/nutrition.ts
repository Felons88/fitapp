export type Sex = 'female' | 'male';
export type Activity = 'sedentary' | 'light' | 'moderate' | 'active';
export type Goal = 'maintain' | 'lose' | 'gain';
export type NutritionInput = { age: number; sex: Sex; weightKg: number; heightCm: number; activity: Activity; goal: Goal; pregnantOrNursing?: boolean; medicalRestriction?: boolean };
export type NutritionResult =
  | { status: 'estimate'; kcal: number; proteinG: number; fatG: number; carbsG: number; bmr: number; tdee: number; method: string; notes: string[] }
  | { status: 'refer_professional'; reason: string }
  | { status: 'invalid_input'; field: string };

const FACTORS: Record<Activity, number> = { sedentary: 1.2, light: 1.375, moderate: 1.55, active: 1.725 };
const FLOOR: Record<Sex, number> = { female: 1200, male: 1500 };
const MAX_DEFICIT_KCAL = 500;
const MAX_SURPLUS_KCAL = 300;

/**
 * F33: Mifflin-St Jeor adult estimate with moderate goal bounds. Educational estimate, not a prescription.
 * Declines (with no numbers) for minors, pregnancy/nursing and medical restrictions.
 */
export function nutritionTargets(i: NutritionInput): NutritionResult {
  if (!Number.isFinite(i.age) || i.age < 13 || i.age > 110) return { status: 'invalid_input', field: 'age' };
  if (!Number.isFinite(i.weightKg) || i.weightKg < 30 || i.weightKg > 400) return { status: 'invalid_input', field: 'weightKg' };
  if (!Number.isFinite(i.heightCm) || i.heightCm < 120 || i.heightCm > 250) return { status: 'invalid_input', field: 'heightCm' };
  if (i.age < 18) return { status: 'refer_professional', reason: 'RepSense provides nutrition estimates for adults only. Please speak with a doctor or registered dietitian.' };
  if (i.pregnantOrNursing) return { status: 'refer_professional', reason: 'Nutrition needs change during pregnancy and nursing. Please follow guidance from your healthcare provider.' };
  if (i.medicalRestriction) return { status: 'refer_professional', reason: 'With a medical condition or dietary restriction, targets should come from your healthcare provider or a registered dietitian.' };

  const bmr = 10 * i.weightKg + 6.25 * i.heightCm - 5 * i.age + (i.sex === 'male' ? 5 : -161);
  const tdee = bmr * FACTORS[i.activity];
  const notes: string[] = ['Estimate based on the Mifflin-St Jeor equation; individual needs vary.'];
  let kcal = tdee;
  if (i.goal === 'lose') { kcal = tdee - Math.min(MAX_DEFICIT_KCAL, tdee * 0.2); notes.push('Moderate deficit (at most 20% or 500 kcal).'); }
  if (i.goal === 'gain') { kcal = tdee + Math.min(MAX_SURPLUS_KCAL, tdee * 0.1); notes.push('Small surplus (at most 10% or 300 kcal).'); }
  if (kcal < FLOOR[i.sex]) { kcal = FLOOR[i.sex]; notes.push(`Raised to the minimum of ${FLOOR[i.sex]} kcal; lower intake should only be done under professional supervision.`); }

  const proteinG = Math.round(i.weightKg * (i.goal === 'lose' ? 2.0 : 1.8));
  const fatG = Math.round((kcal * 0.27) / 9);
  const carbsG = Math.max(0, Math.round((kcal - proteinG * 4 - fatG * 9) / 4));
  return { status: 'estimate', kcal: Math.round(kcal), proteinG, fatG, carbsG, bmr: Math.round(bmr), tdee: Math.round(tdee), method: 'mifflin-st-jeor', notes };
}
