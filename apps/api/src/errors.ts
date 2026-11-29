import type { Problem } from '@repsense/contracts';

export class HttpError extends Error {
  constructor(
    public status: number,
    public code: Problem['code'],
    message: string,
    public fieldErrors: Problem['field_errors'] = [],
    public extra?: Record<string, unknown>,
  ) {
    super(message);
  }
}

/** Maps Postgres errors to safe typed problems; never leaks raw driver messages. */
export function fromPg(e: unknown): HttpError | undefined {
  const code = (e as { code?: string })?.code;
  switch (code) {
    case 'P0002': return new HttpError(404, 'not_found', 'Resource not found');
    case '42501': return new HttpError(403, 'forbidden', 'Not permitted');
    case '23505': return new HttpError(409, 'conflict', 'Resource already exists');
    case '23503': return new HttpError(422, 'validation_failed', 'Referenced resource does not exist');
    case '23514': case '22023': case '22P02': return new HttpError(422, 'validation_failed', 'Invalid value');
    case '53400': return new HttpError(429, 'quota_exceeded', 'Usage quota exceeded for this period');
    case '55000': return new HttpError(409, 'conflict', 'Resource is closed');
    default: return undefined;
  }
}
