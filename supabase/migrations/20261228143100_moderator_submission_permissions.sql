-- Moderators can review ordinary task submissions, but retain no administrator powers.
create or replace function public.can_review_submissions()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.status = 'approved'
      and p.role in ('admin'::public.member_role, 'moderator'::public.member_role)
  );
$$;
revoke all on function public.can_review_submissions() from public, anon;
grant execute on function public.can_review_submissions() to authenticated;

drop policy if exists "members read own submissions" on public.submissions;
create policy "members and moderators read submissions"
on public.submissions for select to authenticated
using (member_id = (select auth.uid()) or (select public.can_review_submissions()));

create or replace function public.review_submission(p_submission_id uuid, p_approve boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member uuid;
  v_note text;
  v_title text;
  v_points integer;
  v_type text;
  v_actor uuid := auth.uid();
begin
  if v_actor is null or not public.can_review_submissions() then
    raise exception 'Только администратор или модератор может проверять задания';
  end if;
  select s.member_id,s.note,t.title,t.points,t.task_type
    into v_member,v_note,v_title,v_points,v_type
  from public.submissions s
  left join public.tasks t on t.id=s.task_id
  where s.id=p_submission_id and s.status='pending'
  for update of s;
  if not found then raise exception 'Заявка не найдена или уже обработана'; end if;
  if v_type='team' then raise exception 'Командные задания может распределять только администратор'; end if;
  update public.submissions
  set status=case when p_approve then 'approved'::public.submission_status else 'rejected'::public.submission_status end,
      reviewed_at=now(), reviewed_by=v_actor
  where id=p_submission_id;
  if p_approve then
    insert into public.score_events(member_id,points,reason,submission_id,created_by)
    values(v_member,coalesce(v_points,1),'Задание: '||coalesce(v_title,v_note,'выполнено'),p_submission_id,v_actor);
  end if;
  insert into public.notifications(recipient_id,type,title,body,data)
  values(
    v_member,
    'submission_result',
    case when p_approve then 'Задание подтверждено ✓' else 'Задание отклонено' end,
    case when p_approve then 'Твоё выполнение «'||coalesce(v_title,'задания')||'» подтверждено. Начислено +'||coalesce(v_points,1)||' кармы.'
         else 'Твоё выполнение «'||coalesce(v_title,'задания')||'» не было подтверждено.' end,
    jsonb_build_object('submission_id',p_submission_id,'approved',p_approve)
  );
end;
$$;
revoke all on function public.review_submission(uuid,boolean) from public, anon;
grant execute on function public.review_submission(uuid,boolean) to authenticated;

drop policy if exists "approved members read active tasks" on public.tasks;
create policy "approved members and moderators read tasks"
on public.tasks for select to authenticated
using (
  (active and exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.status='approved'))
  or (select public.can_review_submissions())
);
