-- Add the dedicated moderator role before policies/functions start referencing it.
alter type public.member_role add value if not exists 'moderator';
