import { SandboxVoiceSession, type VoiceSessionProvider } from '@repsense/providers';
import { validateToolCall, ToolCall } from '@repsense/contracts';
import { HttpError } from './errors.js';
import { withUser } from './db.js';
import type { Ctx } from './routes-extra.js';

/**
 * F02: voice-coach session minting. The provider key never reaches the client —
 * the server mints a short-lived client token. Until realtime credentials land
 * (blockers.json), the sandbox adapter returns clientToken=null and status 503-style
 * honesty in the payload rather than pretending a session exists.
 */
export function registerVoiceRoutes(ctx: Ctx, provider: VoiceSessionProvider = new SandboxVoiceSession()): void {
  const { app, pool, authenticate, wrap, parse } = ctx;

  app.post('/v1/voice/session', async (req, reply) => {
    const userId = await authenticate(req);
    const ent = await withUser(pool, userId, async (c) =>
      (await c.query("select tier from public.entitlements where (expires_at is null or expires_at > now()) limit 1")).rows[0]?.tier as string | undefined);
    const tier = (ent ?? 'free') as 'free' | 'pro' | 'elite';
    let session;
    try {
      session = await provider.createSession({ userId, entitlement: tier });
    } catch {
      throw new HttpError(403, 'entitlement_required', 'Voice coaching requires a Pro or Elite subscription');
    }
    return wrap(req, {
      session_id: session.sessionId,
      client_token: session.clientToken,
      expires_at: session.expiresAt,
      model: session.model,
      sandbox: session.sandbox,
      provider: provider.status().provider,
      available: session.clientToken !== null,
    }, 0);
  });

  /**
   * F09: server-side validation mirror of the client tool-call gate. The client sends
   * a parsed model tool call; we re-validate so the UI can never execute an
   * unconfirmed write. Read tools return requires_confirmation=false.
   */
  app.post('/v1/voice/validate-tool', async (req) => {
    await authenticate(req);
    const call = parse(ToolCall, req.body);
    const r = validateToolCall(call);
    if (!r.ok) throw new HttpError(422, 'validation_failed', 'Invalid tool call', [{ field: 'args', message: r.error }]);
    return wrap(req, { valid: true, requires_confirmation: r.requiresConfirmation }, 0);
  });
}
