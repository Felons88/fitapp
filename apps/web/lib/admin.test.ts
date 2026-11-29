import { describe, expect, it } from "vitest";
import { checkAdmin, type Verify } from "./admin";

const ok = (payload: Record<string, unknown>): Verify => async () => ({ payload });
const bad: Verify = async () => { throw new Error("invalid signature"); };

describe("checkAdmin (fail closed)", () => {
  it("rejects a missing token", async () => expect(await checkAdmin(undefined, ok({}))).toEqual({ ok: false }));
  it("rejects an invalid token", async () => expect(await checkAdmin("t", bad)).toEqual({ ok: false }));
  it("rejects ordinary users and unknown roles", async () => {
    expect((await checkAdmin("t", ok({ aal: "aal2" }))).ok).toBe(false);
    expect((await checkAdmin("t", ok({ aal: "aal2", app_metadata: { admin_role: "root" } }))).ok).toBe(false);
  });
  it("requires MFA (aal2)", async () => expect((await checkAdmin("t", ok({ aal: "aal1", app_metadata: { admin_role: "owner" } }))).ok).toBe(false));
  it("accepts an allow-listed role with MFA", async () =>
    expect(await checkAdmin("t", ok({ aal: "aal2", app_metadata: { admin_role: "support" } }))).toEqual({ ok: true, role: "support" }));
});
