import { z } from 'zod';
import { IsoTime, Uuid, Version } from './common.js';

// ---- F43 friends and accountability ----

export const FriendshipStatus = z.enum(['pending', 'accepted', 'declined', 'revoked', 'blocked']);

export const FriendRequestCreate = z.object({ id: Uuid, friend_id: Uuid }).strict().openapi('FriendRequestCreate');

export const ProfileVisibility = z.object({ visibility: z.enum(['private', 'friends']) }).strict().openapi('ProfileVisibility');

export const Friendship = z
  .object({ id: Uuid, owner_id: Uuid, friend_id: Uuid, status: FriendshipStatus, blocked_by: Uuid.nullable(), version: Version })
  .strict()
  .openapi('Friendship');

export const FriendsView = z
  .object({
    friends: z.array(z.object({ id: Uuid, friend_id: Uuid, since: IsoTime.nullable() }).strict()),
    incoming: z.array(z.object({ id: Uuid, from: Uuid, requested_at: IsoTime.nullable() }).strict()),
    outgoing: z.array(z.object({ id: Uuid, to: Uuid, requested_at: IsoTime.nullable() }).strict()),
    blocked: z.array(z.object({ id: Uuid, blocked_id: Uuid }).strict()),
  })
  .strict()
  .openapi('FriendsView');

export const FriendActivity = z
  .object({
    friend_id: Uuid,
    completed_sessions: z.number().int().nonnegative(),
    recent_sessions: z.array(z.object({ id: Uuid, title: z.string(), status: z.string(), started_at: IsoTime.nullable(), ended_at: IsoTime.nullable() }).strict()),
  })
  .strict()
  .openapi('FriendActivity');

// ---- F46 fitness challenges ----

export const ChallengeGoalType = z.enum(['sessions', 'reps']);
export const ChallengeJoinPolicy = z.enum(['invite', 'friends']);
export const ChallengeStatus = z.enum(['active', 'ended']);
export const ChallengeMemberStatus = z.enum(['invited', 'joined', 'left']);

export const CreateChallenge = z
  .object({
    id: Uuid,
    title: z.string().trim().min(1).max(120),
    goal_type: ChallengeGoalType,
    goal_target: z.number().int().min(1).max(1_000_000),
    join_policy: ChallengeJoinPolicy,
    starts_at: IsoTime,
    ends_at: IsoTime,
    invite_ids: z.array(Uuid).max(50).default([]),
  })
  .strict()
  .refine((v) => new Date(v.ends_at) > new Date(v.starts_at), { message: 'ends_at must be after starts_at', path: ['ends_at'] })
  .openapi('CreateChallenge');

export const ChallengeMember = z.object({ member_id: Uuid, status: ChallengeMemberStatus, since: IsoTime.nullable() }).strict().openapi('ChallengeMember');

export const Challenge = z
  .object({
    id: Uuid,
    owner_id: Uuid,
    title: z.string(),
    goal_type: ChallengeGoalType,
    goal_target: z.number().int(),
    join_policy: ChallengeJoinPolicy,
    status: ChallengeStatus,
    starts_at: IsoTime,
    ends_at: IsoTime,
    version: Version,
  })
  .strict()
  .openapi('Challenge');

export const ChallengeProgress = z
  .object({ challenge_id: Uuid, progress: z.array(z.object({ member_id: Uuid, value: z.number() }).strict()) })
  .strict()
  .openapi('ChallengeProgress');
