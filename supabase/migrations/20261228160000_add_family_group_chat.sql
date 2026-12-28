create table if not exists public.chat_messages (
 id uuid primary key default gen_random_uuid(),
 sender_id uuid not null references public.profiles(id) on delete cascade,
 body text not null check (char_length(btrim(body)) between 1 and 1000),
 mentions uuid[] not null default '{}'::uuid[],
 created_at timestamptz not null default now()
);
create index if not exists chat_messages_created_at_idx on public.chat_messages(created_at desc);
alter table public.chat_messages enable row level security;
revoke all on public.chat_messages from public,anon,authenticated;
grant select, delete on public.chat_messages to authenticated;
create policy "approved family reads chat" on public.chat_messages
for select to authenticated using (
 exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.status='approved')
);
create policy "senders and moderators delete chat" on public.chat_messages
for delete to authenticated using (
 sender_id=(select auth.uid())
 or exists(select 1 from public.profiles p where p.id=(select auth.uid()) and p.status='approved' and p.role in ('admin'::public.member_role,'moderator'::public.member_role))
);
create or replace function public.send_family_chat_message(p_body text,p_mentions uuid[] default '{}'::uuid[])
returns uuid language plpgsql security definer set search_path=''
as $$
declare
 v_actor uuid:=auth.uid();
 v_sender public.profiles%rowtype;
 v_mentions uuid[]:=coalesce(p_mentions,'{}'::uuid[]);
 v_message_id uuid;
 v_mention_count integer;
begin
 if v_actor is null then raise exception 'Необходимо войти в аккаунт'; end if;
 select * into v_sender from public.profiles where id=v_actor and status='approved';
 if not found then raise exception 'Доступ к семейному чату закрыт'; end if;
 if p_body is null or char_length(btrim(p_body))<1 or char_length(p_body)>1000 then raise exception 'Сообщение должно содержать от 1 до 1000 символов'; end if;
 select count(distinct x) into v_mention_count from unnest(v_mentions) x;
 if v_mention_count>10 then raise exception 'Можно отметить не более 10 участников'; end if;
 if exists(select 1 from unnest(v_mentions) x left join public.profiles p on p.id=x and p.status='approved' where p.id is null) then raise exception 'В упоминании есть недоступный участник'; end if;
 insert into public.chat_messages(sender_id,body,mentions) values(v_actor,btrim(p_body),array(select distinct x from unnest(v_mentions) x where x<>v_actor)) returning id into v_message_id;
 insert into public.notifications(recipient_id,type,title,body,data)
 select x,'chat_mention','Тебя упомянули в семейном чате',left(v_sender.display_name||': '||btrim(p_body),180),jsonb_build_object('message_id',v_message_id)
 from unnest(v_mentions) x where x<>v_actor;
 return v_message_id;
end;
$$;
revoke all on function public.send_family_chat_message(text,uuid[]) from public,anon;
grant execute on function public.send_family_chat_message(text,uuid[]) to authenticated;
alter table public.notifications drop constraint if exists notifications_type_check;
alter table public.notifications add constraint notifications_type_check check (type = any (array['score','submission_new','submission_result','wishlist','family','task_new','task_won','team_task_result','chat_mention']::text[]));
do $$ begin
 if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='chat_messages') then alter publication supabase_realtime add table public.chat_messages; end if;
end $$;