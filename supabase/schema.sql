create extension if not exists pgcrypto;

create table if not exists staff_users (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null unique,
  display_name text,
  role text not null default 'staff' check (role in ('staff', 'admin')),
  created_at timestamptz not null default now()
);

do $$
declare
  constraint_name text;
begin
  select conname into constraint_name
  from pg_constraint
  where conrelid = 'public.staff_users'::regclass
    and contype = 'c'
    and pg_get_constraintdef(oid) like '%role%';

  if constraint_name is not null then
    execute format('alter table staff_users drop constraint %I', constraint_name);
  end if;
end $$;

update staff_users
set role = 'super_admin'
where role = 'admin';

alter table staff_users
  alter column role set default 'staff',
  add constraint staff_users_role_check check (role in ('staff', 'super_admin'));

alter table staff_users add column if not exists deleted_at timestamptz;
alter table staff_users add column if not exists deleted_by uuid references staff_users(id);
alter table staff_users add column if not exists first_name text;
alter table staff_users add column if not exists last_name text;
alter table staff_users add column if not exists date_of_birth date;
alter table staff_users add column if not exists gender text;
alter table staff_users add column if not exists tel text;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.staff_users'::regclass
      and conname = 'staff_users_gender_check'
  ) then
    alter table staff_users
      add constraint staff_users_gender_check check (gender is null or gender in ('female', 'male', 'other', 'prefer_not_to_say'));
  end if;
end $$;

create table if not exists staff_permissions (
  staff_id uuid not null references staff_users(id) on delete cascade,
  feature_key text not null check (feature_key in (
    'dashboard',
    'test_catalog',
    'generate_links',
    'view_results',
    'view_reports',
    'hours_cross_check',
    'staff_management'
  )),
  granted_by uuid references staff_users(id),
  granted_at timestamptz not null default now(),
  primary key (staff_id, feature_key)
);

do $$
declare
  permission_constraint_name text;
begin
  select conname into permission_constraint_name
  from pg_constraint
  where conrelid = 'public.staff_permissions'::regclass
    and contype = 'c'
    and pg_get_constraintdef(oid) like '%feature_key%';

  if permission_constraint_name is not null then
    execute format('alter table staff_permissions drop constraint %I', permission_constraint_name);
  end if;
end $$;

alter table staff_permissions
  add constraint staff_permissions_feature_key_check check (feature_key in (
    'dashboard',
    'test_catalog',
    'generate_links',
    'view_results',
    'view_reports',
    'hours_cross_check',
    'staff_management'
  ));

create table if not exists tests (
  id text primary key,
  title text not null,
  subject text not null,
  level text not null,
  status text not null default 'active' check (status in ('active', 'inactive')),
  total_points int not null default 20,
  created_at timestamptz not null default now()
);

alter table tests add column if not exists app_path text not null default '/tests/starter-progress-listening/start';

create table if not exists test_questions (
  id text primary key,
  test_id text not null references tests(id) on delete cascade,
  part text not null,
  prompt text not null,
  answer_key jsonb not null,
  transcript_ref text,
  points numeric not null default 1,
  position int not null
);

create table if not exists students (
  id uuid primary key default gen_random_uuid(),
  full_name text not null,
  nickname text not null,
  date_of_birth date not null,
  created_at timestamptz not null default now()
);

create table if not exists test_assignments (
  id uuid primary key default gen_random_uuid(),
  test_id text not null references tests(id),
  assignment_token text not null unique default replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''),
  status text not null default 'active' check (status in ('active', 'closed', 'expired')),
  branch text,
  created_by uuid references staff_users(id),
  created_at timestamptz not null default now()
);

alter table test_assignments add column if not exists branch text;

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conrelid = 'public.test_assignments'::regclass
      and conname = 'test_assignments_branch_check'
  ) then
    alter table test_assignments
      add constraint test_assignments_branch_check check (branch is null or branch in ('ram', 'ekamai'));
  end if;
end $$;

create table if not exists test_attempts (
  id uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references test_assignments(id),
  student_id uuid not null references students(id),
  test_id text not null references tests(id),
  test_date date not null,
  score_total numeric not null,
  score_possible numeric not null,
  score_percent int not null,
  submitted_at timestamptz not null default now()
);

create table if not exists attempt_answers (
  id uuid primary key default gen_random_uuid(),
  attempt_id uuid not null references test_attempts(id) on delete cascade,
  question_id text not null references test_questions(id),
  part text not null,
  prompt text not null,
  response text not null,
  correct_answer text not null,
  is_correct boolean not null,
  awarded_points numeric not null default 0,
  possible_points numeric not null default 1,
  grading_details jsonb not null default '{}'::jsonb,
  transcript_ref text,
  position int not null
);

drop function if exists list_admin_results();
drop function if exists get_admin_result(uuid);
drop function if exists create_test_assignment(text);
drop function if exists get_assignment(text);
drop function if exists update_staff_access(uuid, text, text[]);
drop function if exists update_staff_access(uuid, text, text[], text);
drop view if exists admin_attempt_results;

alter table test_questions alter column points type numeric using points::numeric;
alter table test_attempts alter column score_total type numeric using score_total::numeric;
alter table test_attempts alter column score_possible type numeric using score_possible::numeric;
alter table attempt_answers add column if not exists awarded_points numeric not null default 0;
alter table attempt_answers add column if not exists possible_points numeric not null default 1;
alter table attempt_answers add column if not exists grading_details jsonb not null default '{}'::jsonb;
update attempt_answers
set awarded_points = possible_points
where is_correct = true
  and awarded_points = 0
  and grading_details = '{}'::jsonb;

alter table staff_users enable row level security;
alter table staff_permissions enable row level security;
alter table tests enable row level security;
alter table test_questions enable row level security;
alter table students enable row level security;
alter table test_assignments enable row level security;
alter table test_attempts enable row level security;
alter table attempt_answers enable row level security;

create or replace function is_staff()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from staff_users
    where id = auth.uid()
      and deleted_at is null
  );
$$;

create or replace function is_super_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from staff_users
    where id = auth.uid()
      and role = 'super_admin'
      and deleted_at is null
  );
$$;

create or replace function has_staff_permission(p_feature_key text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from staff_users
    where id = auth.uid()
      and role = 'super_admin'
      and deleted_at is null
  )
  or exists (
    select 1
    from staff_permissions p
    join staff_users s on s.id = p.staff_id
    where p.staff_id = auth.uid()
      and p.feature_key = p_feature_key
      and s.deleted_at is null
  );
$$;

create or replace function require_staff_permission(p_feature_key text)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not has_staff_permission(p_feature_key) then
    raise exception 'Not authorized for %', p_feature_key;
  end if;
end;
$$;

-- SPIP Year 8 English Pre-test with audited Cambridge objective keys and B2 writing rubrics.
begin;

insert into tests (id, title, subject, level, status, total_points, app_path)
values (
  'spip-year-8-english-pre',
  'SPIP Year 8 English Pre-test',
  'English',
  'SPIP Year 8',
  'active',
  79,
  '/tests/spip-year-8-english-pre/start'
)
on conflict (id) do update set
  title = excluded.title,
  subject = excluded.subject,
  level = excluded.level,
  status = 'active',
  total_points = excluded.total_points,
  app_path = excluded.app_path;

delete from test_questions where test_id = 'spip-year-8-english-pre';

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
  ('spip-y8e-r1-8', 'spip-year-8-english-pre', 'Reading Part 1', 'Complete gaps 1-8 in What is genealogy?', '{"source":"mathMultiPart","id":"spip-y8e-r1-8","points":8,"display":"1 B; 2 C; 3 B; 4 D; 5 C; 6 A; 7 D; 8 B","status":"official","parts":[{"id":"gap1","accepted":["b"],"points":1},{"id":"gap2","accepted":["c"],"points":1},{"id":"gap3","accepted":["b"],"points":1},{"id":"gap4","accepted":["d"],"points":1},{"id":"gap5","accepted":["c"],"points":1},{"id":"gap6","accepted":["a"],"points":1},{"id":"gap7","accepted":["d"],"points":1},{"id":"gap8","accepted":["b"],"points":1}]}', null, 8, 1),
  ('spip-y8e-r9', 'spip-year-8-english-pre', 'Reading Part 2', 'The Le Mans race track in France was (9) _____ I first saw some guys doing motorbike stunts.', '{"source":"rwAnswers","id":"spip-y8e-r9","accepted":["where"],"display":"where","status":"official"}', null, 1, 2),
  ('spip-y8e-r10', 'spip-year-8-english-pre', 'Reading Part 2', 'I was (10) _____ impressed I went straight home.', '{"source":"rwAnswers","id":"spip-y8e-r10","accepted":["so"],"display":"so","status":"official"}', null, 1, 3),
  ('spip-y8e-r11', 'spip-year-8-english-pre', 'Reading Part 2', 'I taught (11) _____ to do the same.', '{"source":"rwAnswers","id":"spip-y8e-r11","accepted":["myself"],"display":"myself","status":"official"}', null, 1, 4),
  ('spip-y8e-r12', 'spip-year-8-english-pre', 'Reading Part 2', 'I have a degree (12) _____ mechanical engineering.', '{"source":"rwAnswers","id":"spip-y8e-r12","accepted":["in"],"display":"in","status":"official"}', null, 1, 5),
  ('spip-y8e-r13', 'spip-year-8-english-pre', 'Reading Part 2', 'I look at the physics (13) _____ lies behind each stunt.', '{"source":"rwAnswers","id":"spip-y8e-r13","accepted":["which","that"],"display":"which / that","status":"official"}', null, 1, 6),
  ('spip-y8e-r14', 'spip-year-8-english-pre', 'Reading Part 2', 'I have to work (14) _____ every stunt I do.', '{"source":"rwAnswers","id":"spip-y8e-r14","accepted":["out","on","at"],"display":"out / on / at","status":"official"}', null, 1, 7),
  ('spip-y8e-r15', 'spip-year-8-english-pre', 'Reading Part 2', 'Apart (15) _____ some minor mechanical problem, nothing ever goes wrong.', '{"source":"rwAnswers","id":"spip-y8e-r15","accepted":["from"],"display":"from","status":"official"}', null, 1, 8),
  ('spip-y8e-r16', 'spip-year-8-english-pre', 'Reading Part 2', 'I never feel in (16) _____ kind of danger.', '{"source":"rwAnswers","id":"spip-y8e-r16","accepted":["any"],"display":"any","status":"official"}', null, 1, 9),
  ('spip-y8e-r17', 'spip-year-8-english-pre', 'Reading Part 3', 'PRODUCT', '{"source":"rwAnswers","id":"spip-y8e-r17","accepted":["producer","produser"],"display":"producer","status":"official"}', null, 1, 10),
  ('spip-y8e-r18', 'spip-year-8-english-pre', 'Reading Part 3', 'ILL', '{"source":"rwAnswers","id":"spip-y8e-r18","accepted":["illness","illnesses","illnes","illneses"],"display":"illness / illnesses","status":"official"}', null, 1, 11),
  ('spip-y8e-r19', 'spip-year-8-english-pre', 'Reading Part 3', 'EFFECT', '{"source":"rwAnswers","id":"spip-y8e-r19","accepted":["effective","efective","effectve"],"display":"effective","status":"official"}', null, 1, 12),
  ('spip-y8e-r20', 'spip-year-8-english-pre', 'Reading Part 3', 'SCIENCE', '{"source":"rwAnswers","id":"spip-y8e-r20","accepted":["scientists","scientsts","scientits"],"display":"scientists","status":"official"}', null, 1, 13),
  ('spip-y8e-r21', 'spip-year-8-english-pre', 'Reading Part 3', 'ADD', '{"source":"rwAnswers","id":"spip-y8e-r21","accepted":["addition","adition"],"display":"addition","status":"official"}', null, 1, 14),
  ('spip-y8e-r22', 'spip-year-8-english-pre', 'Reading Part 3', 'PRESS', '{"source":"rwAnswers","id":"spip-y8e-r22","accepted":["pressure","presure"],"display":"pressure","status":"official"}', null, 1, 15),
  ('spip-y8e-r23', 'spip-year-8-english-pre', 'Reading Part 3', 'ADVANTAGE', '{"source":"rwAnswers","id":"spip-y8e-r23","accepted":["disadvantage","disadvantge"],"display":"disadvantage","status":"official"}', null, 1, 16),
  ('spip-y8e-r24', 'spip-year-8-english-pre', 'Reading Part 3', 'SPICE', '{"source":"rwAnswers","id":"spip-y8e-r24","accepted":["spicy","spicey"],"display":"spicy","status":"official"}', null, 1, 17),
  ('spip-y8e-r25', 'spip-year-8-english-pre', 'Reading Part 4', 'Joan was in favour of visiting the museum. Joan thought it would be _____ to the museum.', '{"source":"rwAnswers","id":"spip-y8e-r25","accepted":["a good idea to go"],"display":"a good idea to go","status":"official"}', null, 1, 18),
  ('spip-y8e-r26', 'spip-year-8-english-pre', 'Reading Part 4', 'Arthur has the talent to become a concert pianist. Arthur is so _____ could become a concert pianist.', '{"source":"rwAnswers","id":"spip-y8e-r26","accepted":["talented that he","talanted that he"],"display":"talented that he","status":"official"}', null, 1, 19),
  ('spip-y8e-r27', 'spip-year-8-english-pre', 'Reading Part 4', 'Do you know when the match starts, Sally? asked Mary. Mary asked Sally _____ time the match started.', '{"source":"rwAnswers","id":"spip-y8e-r27","accepted":["if she knew what","if she knew the","if she new what","if she new the"],"display":"if she knew what / if she knew the","status":"official"}', null, 1, 20),
  ('spip-y8e-r28', 'spip-year-8-english-pre', 'Reading Part 4', 'I knocked for ages at Ruth''s door but I got no reply. I _____ knocking at Ruth''s door but I got no reply.', '{"source":"rwAnswers","id":"spip-y8e-r28","accepted":["spent a long time","took a long time","was a long time","spnet a long time"],"display":"spent / took / was a long time","status":"official"}', null, 1, 21),
  ('spip-y8e-r29', 'spip-year-8-english-pre', 'Reading Part 4', 'Everyone says that the band is planning a world tour next year. The band _____ planning a world tour next year.', '{"source":"rwAnswers","id":"spip-y8e-r29","accepted":["is said to be","are said to be"],"display":"is / are said to be","status":"official"}', null, 1, 22),
  ('spip-y8e-r30', 'spip-year-8-english-pre', 'Reading Part 4', 'I would prefer not to cancel the meeting. I would rather _____ the meeting.', '{"source":"rwAnswers","id":"spip-y8e-r30","accepted":["not call off","not call of","you didn''t call off","you did not call off","we didn''t call off","we did not call off"],"display":"not call off / you or we didn''t call off","status":"official"}', null, 1, 23),
  ('spip-y8e-r31', 'spip-year-8-english-pre', 'Reading Part 5', 'In the first paragraph, what is Caitlin''s main point about the island?', '{"source":"rwAnswers","id":"spip-y8e-r31","accepted":["c"],"display":"C","status":"official"}', null, 1, 24),
  ('spip-y8e-r32', 'spip-year-8-english-pre', 'Reading Part 5', 'What does Caitlin suggest about her father?', '{"source":"rwAnswers","id":"spip-y8e-r32","accepted":["d"],"display":"D","status":"official"}', null, 1, 25),
  ('spip-y8e-r33', 'spip-year-8-english-pre', 'Reading Part 5', 'Why does Caitlin emphasise her feelings of discomfort?', '{"source":"rwAnswers","id":"spip-y8e-r33","accepted":["c"],"display":"C","status":"official"}', null, 1, 26),
  ('spip-y8e-r34', 'spip-year-8-english-pre', 'Reading Part 5', 'What is Caitlin''s purpose in describing the island?', '{"source":"rwAnswers","id":"spip-y8e-r34","accepted":["a"],"display":"A","status":"official"}', null, 1, 27),
  ('spip-y8e-r35', 'spip-year-8-english-pre', 'Reading Part 5', 'What does because of that refer to?', '{"source":"rwAnswers","id":"spip-y8e-r35","accepted":["d"],"display":"D","status":"official"}', null, 1, 28),
  ('spip-y8e-r36', 'spip-year-8-english-pre', 'Reading Part 5', 'What do we learn about Caitlin''s reactions to the boy?', '{"source":"rwAnswers","id":"spip-y8e-r36","accepted":["c"],"display":"C","status":"official"}', null, 1, 29),
  ('spip-y8e-w1', 'spip-year-8-english-pre', 'Writing Part 1', 'Write the mandatory environmental essay in 140-190 words.', '{"source":"aiGrade","id":"spip-y8e-w1","points":10,"display":"10-mark scaled B2 writing rubric","status":"writing_rubric"}', null, 10, 30),
  ('spip-y8e-w2', 'spip-year-8-english-pre', 'Writing Part 2', 'Choose and complete one 140-190 word writing task.', '{"source":"aiGrade","id":"spip-y8e-w2","points":10,"display":"10-mark scaled B2 writing rubric","status":"writing_rubric"}', null, 10, 31),
  ('spip-y8e-l1', 'spip-year-8-english-pre', 'Listening Part 1', 'Why is the speaker calling?', '{"source":"rwAnswers","id":"spip-y8e-l1","accepted":["b"],"display":"B","status":"official"}', null, 1, 32),
  ('spip-y8e-l2', 'spip-year-8-english-pre', 'Listening Part 1', 'What should the water-sports centre do?', '{"source":"rwAnswers","id":"spip-y8e-l2","accepted":["b"],"display":"B","status":"official"}', null, 1, 33),
  ('spip-y8e-l3', 'spip-year-8-english-pre', 'Listening Part 1', 'What annoys the tennis player most about interviewers?', '{"source":"rwAnswers","id":"spip-y8e-l3","accepted":["a"],"display":"A","status":"official"}', null, 1, 34),
  ('spip-y8e-l4', 'spip-year-8-english-pre', 'Listening Part 1', 'What is the poet doing?', '{"source":"rwAnswers","id":"spip-y8e-l4","accepted":["c"],"display":"C","status":"official"}', null, 1, 35),
  ('spip-y8e-l5', 'spip-year-8-english-pre', 'Listening Part 1', 'What did the woman think of the TV programme?', '{"source":"rwAnswers","id":"spip-y8e-l5","accepted":["c"],"display":"C","status":"official"}', null, 1, 36),
  ('spip-y8e-l6', 'spip-year-8-english-pre', 'Listening Part 1', 'How does the girl feel about the ice-hockey game?', '{"source":"rwAnswers","id":"spip-y8e-l6","accepted":["a"],"display":"A","status":"official"}', null, 1, 37),
  ('spip-y8e-l7', 'spip-year-8-english-pre', 'Listening Part 1', 'What do both friends like about the restaurant?', '{"source":"rwAnswers","id":"spip-y8e-l7","accepted":["a"],"display":"A","status":"official"}', null, 1, 38),
  ('spip-y8e-l8', 'spip-year-8-english-pre', 'Listening Part 1', 'What type of information is the man giving?', '{"source":"rwAnswers","id":"spip-y8e-l8","accepted":["a"],"display":"A","status":"official"}', null, 1, 39),
  ('spip-y8e-l9', 'spip-year-8-english-pre', 'Listening Part 2', 'What first interested Angela in the spectacled bear?', '{"source":"rwAnswers","id":"spip-y8e-l9","accepted":["name","great name"],"display":"(great) name","status":"official"}', null, 1, 40),
  ('spip-y8e-l10', 'spip-year-8-english-pre', 'Listening Part 2', 'Where else can the bear markings be found?', '{"source":"rwAnswers","id":"spip-y8e-l10","accepted":["chest","chset"],"display":"chest","status":"official"}', null, 1, 41),
  ('spip-y8e-l11', 'spip-year-8-english-pre', 'Listening Part 2', 'In what areas of Argentina have bears been seen?', '{"source":"rwAnswers","id":"spip-y8e-l11","accepted":["northern","northen","nothern"],"display":"northern","status":"official"}', null, 1, 42),
  ('spip-y8e-l12', 'spip-year-8-english-pre', 'Listening Part 2', 'Where do the bears usually live?', '{"source":"rwAnswers","id":"spip-y8e-l12","accepted":["forests","forrests"],"display":"forests","status":"official"}', null, 1, 43),
  ('spip-y8e-l13', 'spip-year-8-english-pre', 'Listening Part 2', 'When do spectacled bears behave differently?', '{"source":"rwAnswers","id":"spip-y8e-l13","accepted":["winter","the winter","wintre"],"display":"(the) winter","status":"official"}', null, 1, 44),
  ('spip-y8e-l14', 'spip-year-8-english-pre', 'Listening Part 2', 'What is the biggest danger to spectacled bears?', '{"source":"rwAnswers","id":"spip-y8e-l14","accepted":["human","humans","the human","the humans","some human","some humans","humens"],"display":"(the / some) human(s)","status":"official"}', null, 1, 45),
  ('spip-y8e-l15', 'spip-year-8-english-pre', 'Listening Part 2', 'What do spectacled bears eat with tree bark?', '{"source":"rwAnswers","id":"spip-y8e-l15","accepted":["berries","beries","berrys"],"display":"berries","status":"official"}', null, 1, 46),
  ('spip-y8e-l16', 'spip-year-8-english-pre', 'Listening Part 2', 'What do bears make when they climb trees?', '{"source":"rwAnswers","id":"spip-y8e-l16","accepted":["platform","a platform","platfrom"],"display":"(a) platform","status":"official"}', null, 1, 47),
  ('spip-y8e-l17', 'spip-year-8-english-pre', 'Listening Part 2', 'What meat do the bears prefer?', '{"source":"rwAnswers","id":"spip-y8e-l17","accepted":["mice","small mice","little mice"],"display":"(small / little) mice","status":"official"}', null, 1, 48),
  ('spip-y8e-l18', 'spip-year-8-english-pre', 'Listening Part 2', 'What amusing item did one man produce?', '{"source":"rwAnswers","id":"spip-y8e-l18","accepted":["diary","funny diary","dairy"],"display":"(funny) diary","status":"official"}', null, 1, 49),
  ('spip-y8e-l19-23', 'spip-year-8-english-pre', 'Listening Part 3', 'Match Speakers 1-5 to options A-H.', '{"source":"mathMultiPart","id":"spip-y8e-l19-23","points":5,"display":"19 G; 20 B; 21 A; 22 H; 23 F","status":"official","parts":[{"id":"speaker1","accepted":["g"],"points":1},{"id":"speaker2","accepted":["b"],"points":1},{"id":"speaker3","accepted":["a"],"points":1},{"id":"speaker4","accepted":["h"],"points":1},{"id":"speaker5","accepted":["f"],"points":1}]}', null, 5, 50);

commit;

insert into public.tests (id, title, subject, level, status, total_points, app_path)
values ('cie-igcse-combined-science-paper-3-diagnostic', 'Combined Science Diagnostic Pre-test', 'Combined Science', 'Core', 'active', 80, '/tests/cie-igcse-combined-science-paper-3-diagnostic/start')
on conflict (id) do nothing;

-- Cambridge 0653/03/SP/25: https://www.cambridgeinternational.org/Images/672378-2025-specimen-mark-scheme-paper-3-.pdf
-- Current diagnostic UI adaptations; historical attempts are preserved.
insert into public.test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position) values
('cie-igcse-cs-p3-diagnostic-q1a', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(a) Complete Table 1.1 for the labelled animal and plant cells.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q1a","points":4,"status":"official-adapted","display":"A: cell membrane; D: site of aerobic respiration; G: support (storage accepted)","parts":[{"id":"aName","accepted":["cell membrane","cell surface membrane"],"points":1,"normalizer":"text"},{"id":"dFunction","accepted":[],"keywords":[["respiration"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"vacuoleLetter","accepted":["G"],"points":1,"normalizer":"text"},{"id":"vacuoleFunction","accepted":[],"keywords":[["support"],["storage"],["stores","cell sap"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 4, 1),
('cie-igcse-cs-p3-diagnostic-q1b', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(b) Complete the order of increasing size between cell and organism using organ, organ system and tissue.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q1b","points":2,"status":"official-adapted","display":"cell → tissue → organ → organ system → organism","parts":[{"id":"first","accepted":["tissue"],"points":1,"normalizer":"text"},{"id":"second","accepted":["organ"],"points":1,"normalizer":"text"},{"id":"third","accepted":["organ system"],"points":1,"normalizer":"text"}],"sequenceGroups":[{"id":"tissue-organ","partIds":["first","second","third"],"acceptedSequence":["tissue","organ"],"points":1},{"id":"organ-system","partIds":["first","second","third"],"acceptedSequence":["organ","organ system"],"points":1}]}'::jsonb, null, 2, 2),
('cie-igcse-cs-p3-diagnostic-q1ci', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(c)(i) State the name of an upper chamber of the heart.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q1ci","points":1,"status":"official-adapted","display":"atrium / atria","parts":[{"id":"answer","accepted":["atrium","atria"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 3),
('cie-igcse-cs-p3-diagnostic-q1cii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(c)(ii) State the type of blood vessel that transports blood to the heart.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q1cii","points":1,"status":"official-adapted","display":"vein","parts":[{"id":"answer","accepted":["vein","veins"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 4),
('cie-igcse-cs-p3-diagnostic-q1ciii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(c)(iii) State the function of red blood cells.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q1ciii","points":1,"status":"official-adapted","display":"transport oxygen","parts":[{"id":"answer","accepted":[],"keywords":[["transport","oxygen"],["carry","oxygen"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 5),
('cie-igcse-cs-p3-diagnostic-q1d', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(d) State one other way, apart from white blood cells, that the human body defends itself against pathogens.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q1d","points":1,"status":"official-adapted","display":"skin / hairs in the nose / mucus / stomach acid","parts":[{"id":"answer","accepted":[],"keywords":[["skin"],["hair","nose"],["mucus"],["stomach","acid"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 6),
('cie-igcse-cs-p3-diagnostic-q2ai', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(a)(i) Complete the sentences to explain the iodine-test results. Only plant X contains ___, showing that photosynthesis requires ___.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q2ai","points":2,"status":"official-adapted","display":"starch; carbon dioxide","parts":[{"id":"substance","accepted":["starch"],"points":1,"normalizer":"text"},{"id":"requirement","accepted":["carbon dioxide","co2"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 7),
('cie-igcse-cs-p3-diagnostic-q2aii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(a)(ii) State the name of the green pigment needed for photosynthesis.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q2aii","points":1,"status":"official-adapted","display":"chlorophyll","parts":[{"id":"answer","accepted":["chlorophyll"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 8),
('cie-igcse-cs-p3-diagnostic-q2bi', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(b)(i) Identify the temperature at which the rate of photosynthesis for plant Q is highest.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q2bi","points":1,"status":"official-adapted","display":"28–30 °C","parts":[{"id":"answer","accepted":["28","29","30","28 c","29 c","30 c","28 °c","29 °c","30 °c"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 9),
('cie-igcse-cs-p3-diagnostic-q2bii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(b)(ii) Desert temperatures are often higher than 40 °C. Complete the two reasoning steps to explain why plant S would not survive.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q2bii","points":2,"status":"official-adapted","display":"Its enzyme stops working above its optimum, so photosynthesis and glucose production stop.","parts":[{"id":"enzyme","accepted":["They stop working because the temperature is too high"],"points":1,"normalizer":"text"},{"id":"result","accepted":["Photosynthesis stops, so glucose is not produced"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 10),
('cie-igcse-cs-p3-diagnostic-q2ci', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(c)(i) Identify part X on the carpel.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q2ci","points":1,"status":"official-adapted","display":"stigma","parts":[{"id":"answer","accepted":["stigma"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 11),
('cie-igcse-cs-p3-diagnostic-q2cii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(c)(ii) Which statement correctly describes fertilisation in an ovule?', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q2cii","points":1,"status":"official-adapted","display":"A pollen nucleus fuses with a nucleus in the ovule.","parts":[{"id":"answer","accepted":["A pollen nucleus fuses with a nucleus in the ovule"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 12),
('cie-igcse-cs-p3-diagnostic-q3ai', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(a)(i) Identify the producer in the food web.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q3ai","points":1,"status":"official-adapted","display":"phytoplankton","parts":[{"id":"answer","accepted":["phytoplankton"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 13),
('cie-igcse-cs-p3-diagnostic-q3aii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(a)(ii) Select each term that describes the puffin in the food web.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q3aii","points":2,"status":"official-adapted","display":"carnivore; tertiary consumer","parts":[{"id":"selected","accepted":["carnivore","tertiary consumer"],"points":2,"normalizer":"set"},{"id":"selected","accepted":["carnivore"],"points":1,"normalizer":"set"},{"id":"selected","accepted":["tertiary consumer"],"points":1,"normalizer":"set"}],"scoringStrategy":"highestCorrect"}'::jsonb, null, 2, 14),
('cie-igcse-cs-p3-diagnostic-q3aiii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(a)(iii) Pollution can kill squid. Explain how this may reduce the number of foxes.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q3aiii","points":2,"status":"official-adapted","display":"Puffins have less squid to eat, then foxes have fewer puffins to eat.","parts":[{"id":"squid","accepted":["Puffins have less food"],"points":1,"normalizer":"text"},{"id":"foxes","accepted":["Fewer puffins means less food for foxes"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 15),
('cie-igcse-cs-p3-diagnostic-q3aiv', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(a)(iv) Which pair gives two valid reasons, other than pollution, why squid may become endangered?', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q3aiv","points":2,"status":"official-adapted","display":"Any two approved causes, such as climate change and overharvesting.","parts":[{"id":"answer","accepted":["Climate change and overharvesting"],"points":2,"normalizer":"text"}]}'::jsonb, null, 2, 16),
('cie-igcse-cs-p3-diagnostic-q3b', 'cie-igcse-combined-science-paper-3-diagnostic', 'Biology 1–3', '(b) Complete the definition: A decomposer gets its ___ from dead or waste ___ material.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q3b","points":2,"status":"official-adapted","display":"energy; organic","parts":[{"id":"first","accepted":["energy"],"points":1,"normalizer":"text"},{"id":"second","accepted":["organic"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 17),
('cie-igcse-cs-p3-diagnostic-q4a', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(a) State the name of the positive electrode in the electrolysis apparatus.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q4a","points":1,"status":"official-adapted","display":"anode","parts":[{"id":"answer","accepted":["anode"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 18),
('cie-igcse-cs-p3-diagnostic-q4b', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(b) Identify the gases produced at the positive and negative electrodes.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q4b","points":2,"status":"official-adapted","display":"positive: chlorine; negative: hydrogen","parts":[{"id":"positive","accepted":["chlorine","cl2"],"points":1,"normalizer":"text"},{"id":"negative","accepted":["hydrogen","h2"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 19),
('cie-igcse-cs-p3-diagnostic-q4ci', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(c)(i) Which statement defines an alkali?', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q4ci","points":1,"status":"official-adapted","display":"a soluble base","parts":[{"id":"answer","accepted":["A base that dissolves in water"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 20),
('cie-igcse-cs-p3-diagnostic-q4cii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(c)(ii) Methyl orange changes from orange to which colour in an alkali?', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q4cii","points":1,"status":"official-adapted","display":"yellow","parts":[{"id":"answer","accepted":["yellow"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 21),
('cie-igcse-cs-p3-diagnostic-q4di', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(d)(i) Complete the word equation: sodium hydroxide + sulfuric acid → ___ + ___.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q4di","points":1,"status":"official-adapted","display":"sodium sulfate + water","parts":[{"id":"product1","accepted":["sodium sulfate"],"points":0.5,"normalizer":"text"},{"id":"product2","accepted":["water"],"points":0.5,"normalizer":"text"}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb, null, 1, 22),
('cie-igcse-cs-p3-diagnostic-q4dii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(d)(ii) State what is meant by an exothermic reaction.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q4dii","points":2,"status":"official-adapted","display":"Thermal energy is transferred to the surroundings, increasing their temperature.","parts":[{"id":"transfer","accepted":["From the reacting chemicals to the surroundings"],"points":1,"normalizer":"text"},{"id":"temperature","accepted":["The temperature of the surroundings increases"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 23),
('cie-igcse-cs-p3-diagnostic-q5a', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(a) State one use of refinery gas and one use of gasoline.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q5a","points":2,"status":"official-adapted","display":"refinery gas: heating/cooking; gasoline: fuel for cars, vans or lorries","parts":[{"id":"refineryGas","accepted":[],"keywords":[["heating"],["cooking"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"gasoline","accepted":[],"keywords":[["car"],["van"],["lorry"],["lorries"],["vehicle"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 24),
('cie-igcse-cs-p3-diagnostic-q5bi', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(b)(i) State the molecular formula of hydrocarbon A.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q5bi","points":1,"status":"official-adapted","display":"C3H8","parts":[{"id":"answer","accepted":["c3h8","C3H8"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 25),
('cie-igcse-cs-p3-diagnostic-q5bii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(b)(ii) State which hydrocarbon is saturated and give a reason.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q5bii","points":1,"status":"official-adapted","display":"A, because all carbon–carbon bonds are single.","parts":[{"id":"hydrocarbon","accepted":["A"],"points":0.5,"normalizer":"text"},{"id":"reason","accepted":["All carbon–carbon bonds are single bonds"],"points":0.5,"normalizer":"text"}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb, null, 1, 26),
('cie-igcse-cs-p3-diagnostic-q5biii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(b)(iii) State the chemical test used to distinguish A and B, and the observation for each.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q5biii","points":2,"status":"official-adapted","display":"Aqueous bromine remains orange with A and is decolourised by B.","parts":[{"id":"test","accepted":[],"keywords":[["aqueous","bromine"],["bromine","water"],["aqueous","br2"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"aObservation","accepted":[],"keywords":[["stays","orange"],["remains","orange"]],"points":0.5,"normalizer":"keywords","reviewRecommended":true},{"id":"bObservation","accepted":[],"keywords":[["decolour"],["colorless"],["colourless"]],"points":0.5,"normalizer":"keywords","reviewRecommended":true}],"markGroups":[{"id":"test","partIds":["test"],"minCorrect":1,"points":1},{"id":"observations","partIds":["aObservation","bObservation"],"minCorrect":2,"points":1}]}'::jsonb, null, 2, 27),
('cie-igcse-cs-p3-diagnostic-q5c', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(c) Complete the balanced equation, including missing state symbols: CH4(g) + ___ O2(___) → CO2(___) + ___ H2O(l).', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q5c","points":2,"status":"official-adapted","display":"CH4(g) + 2O2(g) → CO2(g) + 2H2O(l)","parts":[{"id":"coefficients","accepted":["2, 2","2 2","2,2"],"points":1,"normalizer":"text"},{"id":"states","accepted":["g, g","g g","g,g"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 28),
('cie-igcse-cs-p3-diagnostic-q5d', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(d) State one physical property of methane.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q5d","points":1,"status":"official-adapted","display":"low melting point / low boiling point / low electrical conductivity","parts":[{"id":"answer","accepted":[],"keywords":[["low","melting","point"],["low","boiling","point"],["low","electrical","conductivity"],["poor","electrical","conductor"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 29),
('cie-igcse-cs-p3-diagnostic-q6a', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(a) For an iron atom shown as ⁵⁶₂₆Fe, deduce the number of electrons and neutrons.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q6a","points":2,"status":"official-adapted","display":"26 electrons; 30 neutrons","parts":[{"id":"electrons","accepted":["26"],"points":1,"normalizer":"text"},{"id":"neutrons","accepted":["30"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 30),
('cie-igcse-cs-p3-diagnostic-q6bi', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(b)(i) How does an iron atom form an Fe²⁺ ion?', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q6bi","points":1,"status":"official-adapted","display":"An iron atom loses two electrons.","parts":[{"id":"answer","accepted":["It loses two electrons"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 31),
('cie-igcse-cs-p3-diagnostic-q6bii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(b)(ii) Describe what is observed when aqueous sodium hydroxide is added to aqueous iron(II) ions.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q6bii","points":2,"status":"official-adapted","display":"A green precipitate forms.","parts":[{"id":"answer","accepted":[],"keywords":[["green"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":[],"keywords":[["precipitate"],["ppt"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 32),
('cie-igcse-cs-p3-diagnostic-q6ci', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(c)(i) Why is iron reacting with dilute hydrochloric acid a chemical change?', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q6ci","points":1,"status":"official-adapted","display":"A new substance is made.","parts":[{"id":"answer","accepted":["A new substance is formed"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 33),
('cie-igcse-cs-p3-diagnostic-q6cii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(c)(ii) State the test for hydrogen and the positive result.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q6cii","points":1,"status":"official-adapted","display":"A lighted splint gives a squeaky pop.","parts":[{"id":"answer","accepted":[],"keywords":[["lighted","splint","pop"],["lit","splint","pop"],["burning","splint","pop"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 34),
('cie-igcse-cs-p3-diagnostic-q6d', 'cie-igcse-combined-science-paper-3-diagnostic', 'Chemistry 4–6', '(d) Describe what is meant by a catalyst.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q6d","points":2,"status":"official-adapted","display":"A catalyst increases reaction rate and is unchanged at the end.","parts":[{"id":"rate","accepted":["Increases the rate of reaction"],"points":1,"normalizer":"text"},{"id":"end","accepted":["It remains chemically unchanged"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 35),
('cie-igcse-cs-p3-diagnostic-q7ai', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(a)(i) State the name of component X in the heater circuit.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q7ai","points":1,"status":"official-adapted","display":"electric motor","parts":[{"id":"answer","accepted":["electric motor","motor"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 36),
('cie-igcse-cs-p3-diagnostic-q7aii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(a)(ii) The current in component X is 0.5 A and the current in the heater is 8.3 A. Select the current from the source.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q7aii","points":1,"status":"official-adapted","display":"8.8 A","parts":[{"id":"answer","accepted":["8.8 A"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 37),
('cie-igcse-cs-p3-diagnostic-q7aiii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(a)(iii) A 2.0 kW heater runs for 5.5 hours at $0.15 per kWh. Calculate the cost.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q7aiii","points":2,"status":"official-adapted","display":"$1.65 ($1.70 accepted)","parts":[{"id":"working","accepted":[],"keywords":[["0.15","2.0","5.5"],["0.15","2","5.5"],["cost","power","time"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":["1.65","1.70","$1.65","$1.70"],"points":2,"normalizer":"text"}],"scoringStrategy":"highestCorrect"}'::jsonb, null, 2, 38),
('cie-igcse-cs-p3-diagnostic-q7b', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(b) A wind turbine produces 2200 W. Calculate the energy transferred in 15 seconds.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q7b","points":2,"status":"official-adapted","display":"33 000 J","parts":[{"id":"working","accepted":[],"keywords":[["2200","15"],["energy","power","time"],["e","p","t"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":["33000","33 000","33000 j"],"points":2,"normalizer":"text"}],"scoringStrategy":"highestCorrect"}'::jsonb, null, 2, 39),
('cie-igcse-cs-p3-diagnostic-q7ci', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(c)(i) State the colour of visible light with the longest wavelength.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q7ci","points":1,"status":"official-adapted","display":"red","parts":[{"id":"answer","accepted":["red"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 40),
('cie-igcse-cs-p3-diagnostic-q7cii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(c)(ii) State one other region, apart from visible light, in which most solar energy is radiated.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q7cii","points":1,"status":"official-adapted","display":"infrared or ultraviolet","parts":[{"id":"answer","accepted":["infrared","infra-red","ultraviolet","ultra-violet","uv","ir"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 41),
('cie-igcse-cs-p3-diagnostic-q8ai', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(a)(i) A spacecraft has a mass of 3.1 × 10³ kg. Calculate its weight on Earth. Include the unit.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q8ai","points":3,"status":"official-adapted","display":"30 000 N (30 380 N, 30 400 N, 30.38 kN or 30.4 kN accepted)","parts":[{"id":"working","accepted":[],"keywords":[["3100","9.8"],["3.1","10","9.8"],["weight","mass","gravitational"],["w=mg"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":["30000 n","30 000 n","30 x 10^3 n","30 × 10^3 n","30380 n","30400 n","30.38 kn","30.4 kn"],"points":3,"normalizer":"text"},{"id":"answer","accepted":["30000","30 000","30 x 10^3","30380","30400"],"points":2,"normalizer":"text"}],"scoringStrategy":"highestCorrect"}'::jsonb, null, 3, 42),
('cie-igcse-cs-p3-diagnostic-q8aii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(a)(ii) State what is meant by accelerates.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q8aii","points":1,"status":"official-adapted","display":"increases in speed","parts":[{"id":"answer","accepted":[],"keywords":[["increase","speed"],["gets","faster"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 43),
('cie-igcse-cs-p3-diagnostic-q8aiii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(a)(iii) Calculate the number of hours in 3.2 days.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q8aiii","points":1,"status":"official-adapted","display":"76.8 h","parts":[{"id":"answer","accepted":["76.8","76.8 h","76 h 48 min"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 44),
('cie-igcse-cs-p3-diagnostic-q8aiv', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(a)(iv) The Earth–Moon distance is 384 000 km. Calculate the spacecraft''s average speed using your answer to (a)(iii).', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q8aiv","points":2,"status":"official-adapted","display":"5000 km/h","parts":[{"id":"working","accepted":[],"keywords":[["384000","76.8"],["384 000","76.8"],["speed","distance","time"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":["5000","5000 km/h","5000 km h"],"points":2,"normalizer":"text"}],"scoringStrategy":"highestCorrect"}'::jsonb, null, 2, 45),
('cie-igcse-cs-p3-diagnostic-q8av', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(a)(v) State whether radio waves travel faster, slower or at the same speed as visible light, and give a reason.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q8av","points":1,"status":"official-adapted","display":"same speed; both are electromagnetic waves, which travel at the same speed","parts":[{"id":"speed","accepted":["same","same speed","at the same speed"],"points":0.5,"normalizer":"text"},{"id":"reason","accepted":["Radio waves and visible light are both electromagnetic waves"],"points":0.5,"normalizer":"text"}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb, null, 1, 46),
('cie-igcse-cs-p3-diagnostic-q8b', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(b) State the name of the planet that orbits closest to the Sun.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q8b","points":1,"status":"official-adapted","display":"Mercury","parts":[{"id":"answer","accepted":["Mercury"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 47),
('cie-igcse-cs-p3-diagnostic-q8c', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(c) State the name of the galaxy that contains the Sun.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q8c","points":1,"status":"official-adapted","display":"Milky Way / the Milky Way","parts":[{"id":"answer","accepted":["Milky Way","the Milky Way"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 48),
('cie-igcse-cs-p3-diagnostic-q9a', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(a) Use Table 9.1 to state the electrical property of poly(ethene) and give a reason.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q9a","points":1,"status":"official-adapted","display":"insulator, because it is a plastic/polymer and not a metal or carbon","parts":[{"id":"property","accepted":["insulator"],"points":0.5,"normalizer":"text"},{"id":"reason","accepted":["It is a plastic polymer with no freely moving charged particles"],"points":0.5,"normalizer":"text"}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb, null, 1, 49),
('cie-igcse-cs-p3-diagnostic-q9b', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(b) Predict what happens to a 0.9 g/cm³ poly(ethene) ball in water and in ethanol. Explain using Table 9.1.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q9b","points":2,"status":"official-adapted","display":"It floats in water and sinks in ethanol because its density lies between theirs.","parts":[{"id":"water","accepted":["floats","float"],"points":1,"normalizer":"text"},{"id":"ethanol","accepted":["sinks","sink"],"points":1,"normalizer":"text"},{"id":"explanation","accepted":["Poly(ethene) is less dense than water but more dense than ethanol"],"points":1,"normalizer":"text"}],"markGroups":[{"id":"predictions","partIds":["water","ethanol"],"minCorrect":2,"points":1},{"id":"density","partIds":["explanation"],"minCorrect":1,"points":1}]}'::jsonb, null, 2, 50),
('cie-igcse-cs-p3-diagnostic-q9c', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(c) Identify which particle diagram shows ethanol and sulfur at 25 °C, and explain in terms of particles.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q9c","points":2,"status":"official-adapted","display":"ethanol Y (liquid); sulfur X (solid); a solid is regular/more closely packed and a liquid is irregular/less closely packed","parts":[{"id":"ethanol","accepted":["Y"],"points":0.5,"normalizer":"text"},{"id":"sulfur","accepted":["X"],"points":0.5,"normalizer":"text"},{"id":"explanation","accepted":["Sulfur is solid with a regular particle arrangement; ethanol is liquid with an irregular arrangement","A solid has a regular particle arrangement; a liquid has an irregular arrangement"],"points":1,"normalizer":"text"}],"markGroups":[{"id":"diagrams-and-states","partIds":["ethanol","sulfur","explanation"],"minCorrect":3,"points":1},{"id":"arrangement","partIds":["explanation"],"minCorrect":1,"points":1}]}'::jsonb, null, 2, 51),
('cie-igcse-cs-p3-diagnostic-q9di', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(d)(i) An aluminium mirror has a mass of 9.0 g and density 2.7 g/cm³. Calculate its volume.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q9di","points":2,"status":"official-adapted","display":"3.3 cm³ (3.33 cm³ accepted)","parts":[{"id":"working","accepted":[],"keywords":[["9.0","2.7"],["9","2.7"],["volume","mass","density"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":["3.3","3.33","3.3 cm3","3.33 cm3"],"points":2,"normalizer":"text"}],"scoringStrategy":"highestCorrect"}'::jsonb, null, 2, 52),
('cie-igcse-cs-p3-diagnostic-q9dii', 'cie-igcse-combined-science-paper-3-diagnostic', 'Physics 7–9', '(d)(ii) Choose the completed diagram with a perpendicular normal, the angle of incidence labelled i, and a reflected ray travelling towards the eye.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-diagnostic-q9dii","points":2,"status":"official-adapted","display":"D — perpendicular normal, correctly placed i, and reflected ray towards the eye","parts":[{"id":"answer","accepted":["D"],"points":2,"normalizer":"text"}]}'::jsonb, null, 2, 53)
on conflict (id) do update set part = excluded.part, prompt = excluded.prompt, answer_key = excluded.answer_key, points = excluded.points, position = excluded.position;

drop policy if exists "staff can read tests" on tests;
create policy "staff can read tests" on tests for select using (has_staff_permission('test_catalog') or has_staff_permission('generate_links'));

drop policy if exists "staff can read questions" on test_questions;
create policy "staff can read questions" on test_questions for select using (has_staff_permission('test_catalog') or has_staff_permission('generate_links'));

drop policy if exists "staff can read students" on students;
create policy "staff can read students" on students for select using (has_staff_permission('view_results') or has_staff_permission('view_reports'));

drop policy if exists "staff can read assignments" on test_assignments;
create policy "staff can read assignments" on test_assignments for select using (has_staff_permission('generate_links') or has_staff_permission('view_results') or has_staff_permission('view_reports'));

drop policy if exists "staff can read attempts" on test_attempts;
create policy "staff can read attempts" on test_attempts for select using (has_staff_permission('view_results') or has_staff_permission('view_reports'));

drop policy if exists "staff can read answers" on attempt_answers;
create policy "staff can read answers" on attempt_answers for select using (has_staff_permission('view_results') or has_staff_permission('view_reports'));

drop policy if exists "staff can read own permissions" on staff_permissions;
create policy "staff can read own permissions" on staff_permissions for select using ((staff_id = auth.uid() and is_staff()) or is_super_admin());

insert into tests (id, title, subject, level, status, total_points, app_path)
values
  ('starter-progress-listening', 'Starter Progress Listening', 'English', 'Cambridge Starters', 'active', 20, '/tests/starter-progress-listening/start'),
  ('starter-progress-reading-writing', 'Starter Progress Reading & Writing', 'English', 'Cambridge Starters', 'active', 25, '/tests/starter-progress-reading-writing/start'),
  ('english-literacy-1', 'English Literacy Level 1', 'English', 'English Literacy 1', 'active', 30, '/tests/english-literacy-1/start'),
  ('english-literacy-2', 'English Literacy Level 2', 'English', 'English Literacy 2', 'active', 30, '/tests/english-literacy-2/start'),
  ('english-literacy-3', 'English Literacy Level 3', 'English', 'English Literacy 3', 'active', 30, '/tests/english-literacy-3/start'),
  ('english-literacy-4', 'English Literacy Level 4', 'English', 'English Literacy 4', 'active', 30, '/tests/english-literacy-4/start'),
  ('english-literacy-5', 'English Literacy Level 5', 'English', 'English Literacy 5', 'active', 30, '/tests/english-literacy-5/start'),
  ('math-olympiad-1', 'Math Olympiad Level 1', 'Math', 'Math Olympiad 1', 'active', 30, '/tests/math-olympiad-1/start'),
  ('math-olympiad-2', 'Math Olympiad Level 2', 'Math', 'Math Olympiad 2', 'active', 30, '/tests/math-olympiad-2/start'),
  ('math-olympiad-3', 'Math Olympiad Level 3', 'Math', 'Math Olympiad 3', 'active', 30, '/tests/math-olympiad-3/start'),
  ('math-olympiad-4', 'Math Olympiad Level 4', 'Math', 'Math Olympiad 4', 'active', 30, '/tests/math-olympiad-4/start'),
  ('math-olympiad-5', 'Math Olympiad Level 5', 'Math', 'Math Olympiad 5', 'active', 30, '/tests/math-olympiad-5/start'),
  ('math-olympiad-6', 'Math Olympiad Level 6', 'Math', 'Math Olympiad 6', 'active', 30, '/tests/math-olympiad-6/start'),
  ('spip-year-7-english-pre', 'SPIP Year 7 English Pre-test', 'English', 'SPIP Year 7', 'active', 50, '/tests/spip-year-7-english-pre/start'),
  ('spip-year-7-math-pre', 'SPIP Year 7 Math Pre-test', 'Math', 'SPIP Year 7', 'active', 40, '/tests/spip-year-7-math-pre/start'),
  ('spip-year-7-science-pre', 'SPIP Year 7 Science Pre-test', 'Science', 'SPIP Year 7', 'active', 50, '/tests/spip-year-7-science-pre/start'),
  ('summer-english-level-1-pretest', 'Summer English Level 1 Pre-test', 'English', 'Summer English Level 1', 'active', 30, '/tests/summer-english-level-1-pretest/start'),
  ('summer-english-level-2-pretest', 'Summer English Level 2 Pre-test', 'English', 'Summer English Level 2', 'active', 30, '/tests/summer-english-level-2-pretest/start'),
  ('summer-english-level-3-pretest', 'Summer English Level 3 Pre-test', 'English', 'Summer English Level 3', 'active', 30, '/tests/summer-english-level-3-pretest/start'),
  ('summer-math-level-1-pretest', 'Summer Math Level 1 Pre-test', 'Math', 'Summer Math Level 1', 'active', 30, '/tests/summer-math-level-1-pretest/start'),
  ('summer-math-level-2-pretest', 'Summer Math Level 2 Pre-test', 'Math', 'Summer Math Level 2', 'active', 30, '/tests/summer-math-level-2-pretest/start'),
  ('summer-math-level-3-pretest', 'Summer Math Level 3 Pre-test', 'Math', 'Summer Math Level 3', 'active', 30, '/tests/summer-math-level-3-pretest/start'),
  ('cie-igcse-combined-science-paper-1-core', 'CIE IGCSE Combined Science Paper 1 Core', 'Combined Science', 'Core', 'active', 40, '/tests/cie-igcse-combined-science-paper-1-core/start'),
  ('cie-igcse-combined-science-paper-2-extended', 'CIE IGCSE Combined Science Paper 2 Extended', 'Combined Science', 'Extended', 'active', 40, '/tests/cie-igcse-combined-science-paper-2-extended/start'),
  ('cie-igcse-combined-science-paper-3-core', 'CIE IGCSE Combined Science Paper 3 Core', 'Combined Science', 'Core', 'active', 80, '/tests/cie-igcse-combined-science-paper-3-core/start')
on conflict (id) do update set
  title = excluded.title,
  subject = excluded.subject,
  level = excluded.level,
  status = excluded.status,
  total_points = excluded.total_points,
  app_path = excluded.app_path;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
  ('starter-listening-part1', 'starter-progress-listening', 'Listening Part 1', 'Put each object in the correct place in the room.', '{"source":"mathMultiPart","display":"clock: between the two pictures; book: under the small table; phone: mat; camera: cupboard; shell: table next to the robot","parts":[{"id":"clock","accepted":["between-pictures"],"points":1},{"id":"book","accepted":["under-table"],"points":1},{"id":"phone","accepted":["rug"],"points":1},{"id":"camera","accepted":["cupboard"],"points":1},{"id":"shell","accepted":["robot"],"points":1}],"status":"registry"}', null, 5, 1),
  ('starter-listening-part2', 'starter-progress-listening', 'Listening Part 2', 'Listen and write the answers.', '{"source":"mathMultiPart","display":"1 Alex; 2 eight; 3 three; 4 socks; 5 twelve","parts":[{"id":"p2q1","accepted":["Alex"],"points":1},{"id":"p2q2","accepted":["8","eight","class 8","class eight"],"points":1},{"id":"p2q3","accepted":["3","three"],"points":1},{"id":"p2q4","accepted":["Socks"],"points":1},{"id":"p2q5","accepted":["12","twelve"],"points":1}],"status":"registry"}', null, 5, 2),
  ('starter-listening-p3q1', 'starter-progress-listening', 'Listening Part 3', 'Which is May?', '{"source":"questionMap","accepted":["a"],"display":"A","status":"registry"}', null, 1, 3),
  ('starter-listening-p3q2', 'starter-progress-listening', 'Listening Part 3', 'Which is Nick''s favourite ice-cream?', '{"source":"questionMap","accepted":["b"],"display":"B","status":"registry"}', null, 1, 4),
  ('starter-listening-p3q3', 'starter-progress-listening', 'Listening Part 3', 'What is Ben doing?', '{"source":"questionMap","accepted":["b"],"display":"B","status":"registry"}', null, 1, 5),
  ('starter-listening-p3q4', 'starter-progress-listening', 'Listening Part 3', 'Where is Kim''s doll?', '{"source":"questionMap","accepted":["c"],"display":"C","status":"registry"}', null, 1, 6),
  ('starter-listening-p3q5', 'starter-progress-listening', 'Listening Part 3', 'What is Dad doing?', '{"source":"questionMap","accepted":["a"],"display":"A","status":"registry"}', null, 1, 7),
  ('starter-listening-part4', 'starter-progress-listening', 'Listening Part 4', 'Colour the picture.', '{"source":"mathMultiPart","display":"bird on man''s head: pink; bird in tree: yellow; flying bird: green; bird near house: brown; bird between flowers: red","parts":[{"id":"man-bird","accepted":["#f472b6"],"points":1},{"id":"tree-bird","accepted":["#facc15"],"points":1},{"id":"flying-bird","accepted":["#22c55e"],"points":1},{"id":"standing-bird","accepted":["#8b5a2b"],"points":1},{"id":"flower-bird","accepted":["#ef4444"],"points":1}],"status":"registry"}', null, 5, 8),
  ('starter-rw-p1q1', 'starter-progress-reading-writing', 'Reading & Writing Part 1', 'This is a lizard.', '{"source":"questionMap","accepted":["false"],"display":"false","status":"registry"}', null, 1, 1),
  ('starter-rw-p1q2', 'starter-progress-reading-writing', 'Reading & Writing Part 1', 'This is a bike.', '{"source":"questionMap","accepted":["true"],"display":"true","status":"registry"}', null, 1, 2),
  ('starter-rw-p1q3', 'starter-progress-reading-writing', 'Reading & Writing Part 1', 'This is a pineapple.', '{"source":"questionMap","accepted":["true"],"display":"true","status":"registry"}', null, 1, 3),
  ('starter-rw-p1q4', 'starter-progress-reading-writing', 'Reading & Writing Part 1', 'This is a television.', '{"source":"questionMap","accepted":["false"],"display":"false","status":"registry"}', null, 1, 4),
  ('starter-rw-p1q5', 'starter-progress-reading-writing', 'Reading & Writing Part 1', 'This is a guitar.', '{"source":"questionMap","accepted":["true"],"display":"true","status":"registry"}', null, 1, 5),
  ('starter-rw-p2q1', 'starter-progress-reading-writing', 'Reading & Writing Part 2', 'There are two children in the sea.', '{"source":"questionMap","accepted":["yes"],"display":"yes","status":"registry"}', null, 1, 6),
  ('starter-rw-p2q2', 'starter-progress-reading-writing', 'Reading & Writing Part 2', 'The duck is walking behind the two elephants.', '{"source":"questionMap","accepted":["yes"],"display":"yes","status":"registry"}', null, 1, 7),
  ('starter-rw-p2q3', 'starter-progress-reading-writing', 'Reading & Writing Part 2', 'The girls are playing with a ball.', '{"source":"questionMap","accepted":["no"],"display":"no","status":"registry"}', null, 1, 8),
  ('starter-rw-p2q4', 'starter-progress-reading-writing', 'Reading & Writing Part 2', 'The woman in the boat has got a camera.', '{"source":"questionMap","accepted":["yes"],"display":"yes","status":"registry"}', null, 1, 9),
  ('starter-rw-p2q5', 'starter-progress-reading-writing', 'Reading & Writing Part 2', 'The crocodile is eating a coconut.', '{"source":"questionMap","accepted":["no"],"display":"no","status":"registry"}', null, 1, 10),
  ('starter-rw-p3q1', 'starter-progress-reading-writing', 'Reading & Writing Part 3', 'Write the word.', '{"source":"questionMap","accepted":["jeans"],"display":"jeans","status":"registry"}', null, 1, 11),
  ('starter-rw-p3q2', 'starter-progress-reading-writing', 'Reading & Writing Part 3', 'Write the word.', '{"source":"questionMap","accepted":["shoes"],"display":"shoes","status":"registry"}', null, 1, 12),
  ('starter-rw-p3q3', 'starter-progress-reading-writing', 'Reading & Writing Part 3', 'Write the word.', '{"source":"questionMap","accepted":["jacket"],"display":"jacket","status":"registry"}', null, 1, 13),
  ('starter-rw-p3q4', 'starter-progress-reading-writing', 'Reading & Writing Part 3', 'Write the word.', '{"source":"questionMap","accepted":["handbag"],"display":"handbag","status":"registry"}', null, 1, 14),
  ('starter-rw-p3q5', 'starter-progress-reading-writing', 'Reading & Writing Part 3', 'Write the word.', '{"source":"questionMap","accepted":["trousers"],"display":"trousers","status":"registry"}', null, 1, 15),
  ('starter-rw-p4q1', 'starter-progress-reading-writing', 'Reading & Writing Part 4', 'Long _____ on my head.', '{"source":"questionMap","accepted":["hair"],"display":"hair","status":"registry"}', null, 1, 16),
  ('starter-rw-p4q2', 'starter-progress-reading-writing', 'Reading & Writing Part 4', 'I do not live in a _____ or a garden.', '{"source":"questionMap","accepted":["house"],"display":"house","status":"registry"}', null, 1, 17),
  ('starter-rw-p4q3', 'starter-progress-reading-writing', 'Reading & Writing Part 4', 'I like eating _____ and apples.', '{"source":"questionMap","accepted":["carrots"],"display":"carrots","status":"registry"}', null, 1, 18),
  ('starter-rw-p4q4', 'starter-progress-reading-writing', 'Reading & Writing Part 4', 'I drink _____.', '{"source":"questionMap","accepted":["water"],"display":"water","status":"registry"}', null, 1, 19),
  ('starter-rw-p4q5', 'starter-progress-reading-writing', 'Reading & Writing Part 4', 'A woman, a _____ or a child can ride me.', '{"source":"questionMap","accepted":["man"],"display":"man","status":"registry"}', null, 1, 20),
  ('starter-rw-p5q1', 'starter-progress-reading-writing', 'Reading & Writing Part 5', 'What is the teacher drawing? a ...', '{"source":"questionMap","accepted":["fish"],"display":"fish","status":"registry"}', null, 1, 21),
  ('starter-rw-p5q2', 'starter-progress-reading-writing', 'Reading & Writing Part 5', 'Who is holding the cat? a ...', '{"source":"questionMap","accepted":["girl"],"display":"girl","status":"registry"}', null, 1, 22),
  ('starter-rw-p5q3', 'starter-progress-reading-writing', 'Reading & Writing Part 5', 'What is the teacher doing now?', '{"source":"questionMap","accepted":["writing"],"display":"writing","status":"registry"}', null, 1, 23),
  ('starter-rw-p5q4', 'starter-progress-reading-writing', 'Reading & Writing Part 5', 'Where is the cat now? at the ...', '{"source":"questionMap","accepted":["window"],"display":"window","status":"registry"}', null, 1, 24),
  ('starter-rw-p5q5', 'starter-progress-reading-writing', 'Reading & Writing Part 5', 'How many children are looking at the cat?', '{"source":"questionMap","accepted":["three"],"display":"three","status":"registry"}', null, 1, 25)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  points = excluded.points,
  position = excluded.position;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
  ('spip-y7e-l1', 'spip-year-7-english-pre', 'Listening Part 1', 'What did the girl buy on her shopping trip?', '{"source":"rwAnswers","accepted":["b"],"display":"B","status":"official"}', null, 1, 1),
  ('spip-y7e-l2', 'spip-year-7-english-pre', 'Listening Part 1', 'Why did the plane leave late?', '{"source":"rwAnswers","accepted":["b"],"display":"B","status":"official"}', null, 1, 2),
  ('spip-y7e-l3', 'spip-year-7-english-pre', 'Listening Part 1', 'What activity does the woman want to book for the weekend?', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 3),
  ('spip-y7e-l4', 'spip-year-7-english-pre', 'Listening Part 1', 'Which cake will the girl order?', '{"source":"rwAnswers","accepted":["c"],"display":"C","status":"official"}', null, 1, 4),
  ('spip-y7e-l5', 'spip-year-7-english-pre', 'Listening Part 1', 'How much must customers spend to get a free gift?', '{"source":"rwAnswers","accepted":["b"],"display":"B","status":"official"}', null, 1, 5),
  ('spip-y7e-l6', 'spip-year-7-english-pre', 'Listening Part 1', 'What did the family do on Sunday?', '{"source":"rwAnswers","accepted":["b"],"display":"B","status":"official"}', null, 1, 6),
  ('spip-y7e-l7', 'spip-year-7-english-pre', 'Listening Part 1', 'Which programme is on first?', '{"source":"rwAnswers","accepted":["c"],"display":"C","status":"official"}', null, 1, 7),
  ('spip-y7e-l8', 'spip-year-7-english-pre', 'Listening Part 2', 'What does the girl say about the new clothes shop?', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 8),
  ('spip-y7e-l9', 'spip-year-7-english-pre', 'Listening Part 2', 'How would the pop band''s website be better?', '{"source":"rwAnswers","accepted":["b"],"display":"B","status":"official"}', null, 1, 9),
  ('spip-y7e-l10', 'spip-year-7-english-pre', 'Listening Part 2', 'How does the woman feel about winning an art competition?', '{"source":"rwAnswers","accepted":["c"],"display":"C","status":"official"}', null, 1, 10),
  ('spip-y7e-l11', 'spip-year-7-english-pre', 'Listening Part 2', 'What does the girl think about her flatmate?', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 11),
  ('spip-y7e-l12', 'spip-year-7-english-pre', 'Listening Part 2', 'Why do the friends agree their football team lost?', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 12),
  ('spip-y7e-l13', 'spip-year-7-english-pre', 'Listening Part 2', 'What does the boy want the girl to do after the tennis match?', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 13),
  ('spip-y7e-l14', 'spip-year-7-english-pre', 'Listening Part 3', 'In the National Gardens, the thing that attracted most people was the', '{"source":"rwAnswers","accepted":["waterfall","waterfalls","waterfal","fantastic waterfall","fantastic waterfalls","fantastic waterfal","a waterfall","an waterfall","the waterfall","a fantastic waterfall","an fantastic waterfall","the fantastic waterfall"],"display":"waterfall","status":"official"}', null, 1, 14),
  ('spip-y7e-l15', 'spip-year-7-english-pre', 'Listening Part 3', 'Electronic armbands kept the blank away.', '{"source":"rwAnswers","accepted":["shark","sharks","a shark","an shark","the shark"],"display":"shark","status":"official"}', null, 1, 15),
  ('spip-y7e-l16', 'spip-year-7-english-pre', 'Listening Part 3', 'Anita almost fell off a', '{"source":"rwAnswers","accepted":["horse","a horse","an horse","her horse","the horse"],"display":"horse","status":"official"}', null, 1, 16),
  ('spip-y7e-l17', 'spip-year-7-english-pre', 'Listening Part 3', 'In the capital city, Anita saw a blank in a theatre.', '{"source":"rwAnswers","accepted":["musical","musical show","musical play","a musical","an musical","the musical","a musical show","an musical show","the musical show","a musical play","an musical play","the musical play"],"display":"musical","status":"official"}', null, 1, 17),
  ('spip-y7e-l18', 'spip-year-7-english-pre', 'Listening Part 3', 'Anita enjoyed visiting a farm where blank is produced.', '{"source":"rwAnswers","accepted":["sugar","suger"],"display":"sugar","status":"official"}', null, 1, 18),
  ('spip-y7e-l19', 'spip-year-7-english-pre', 'Listening Part 3', 'Anita bought some blank as gifts.', '{"source":"rwAnswers","accepted":["ring","rings","some ring","some rings"],"display":"rings","status":"official"}', null, 1, 19),
  ('spip-y7e-l20', 'spip-year-7-english-pre', 'Listening Part 4', 'Vicky first went in for competitions because', '{"source":"rwAnswers","accepted":["c"],"display":"C","status":"official"}', null, 1, 20),
  ('spip-y7e-l21', 'spip-year-7-english-pre', 'Listening Part 4', 'As a teenager, Vicky''s training involved', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 21),
  ('spip-y7e-l22', 'spip-year-7-english-pre', 'Listening Part 4', 'What did Vicky find hard about her training programme?', '{"source":"rwAnswers","accepted":["b"],"display":"B","status":"official"}', null, 1, 22),
  ('spip-y7e-l23', 'spip-year-7-english-pre', 'Listening Part 4', 'What helped Vicky to do well in the national finals?', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 23),
  ('spip-y7e-l24', 'spip-year-7-english-pre', 'Listening Part 4', 'As a swimming coach, Vicky thinks she is best at teaching people', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 24),
  ('spip-y7e-l25', 'spip-year-7-english-pre', 'Listening Part 4', 'Why has Vicky started doing long-distance swimming?', '{"source":"rwAnswers","accepted":["c"],"display":"C","status":"official"}', null, 1, 25),
  ('spip-y7e-r1', 'spip-year-7-english-pre', 'Reading Part 1', 'Choose the sentence that best matches the notice.', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 26),
  ('spip-y7e-r2', 'spip-year-7-english-pre', 'Reading Part 1', 'Adam is telling Rachel to', '{"source":"rwAnswers","accepted":["c"],"display":"C","status":"official"}', null, 1, 27),
  ('spip-y7e-r3', 'spip-year-7-english-pre', 'Reading Part 1', 'Choose the sentence that best matches the laboratory notice.', '{"source":"rwAnswers","accepted":["c"],"display":"C","status":"official"}', null, 1, 28),
  ('spip-y7e-r4', 'spip-year-7-english-pre', 'Reading Part 1', 'Choose the sentence that best matches Tom''s message to Jane.', '{"source":"rwAnswers","accepted":["b"],"display":"B","status":"official"}', null, 1, 29),
  ('spip-y7e-r5', 'spip-year-7-english-pre', 'Reading Part 1', 'Choose the sentence that best matches the Careers Centre notice.', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 30),
  ('spip-y7e-r6', 'spip-year-7-english-pre', 'Reading Part 2', 'Jenny wants locally-produced traditional food, somewhere convenient to eat, and a market near local attractions.', '{"source":"rwAnswers","accepted":["f"],"display":"F","status":"official"}', null, 1, 31),
  ('spip-y7e-r7', 'spip-year-7-english-pre', 'Reading Part 2', 'Matt wants reasonably priced clothes, something hot to eat, and rare recordings by different bands.', '{"source":"rwAnswers","accepted":["g"],"display":"G","status":"official"}', null, 1, 32),
  ('spip-y7e-r8', 'spip-year-7-english-pre', 'Reading Part 2', 'Sammie wants to visit after spending the day in the city, photograph a historic place, and buy a painting by an unknown artist.', '{"source":"rwAnswers","accepted":["b"],"display":"B","status":"official"}', null, 1, 33),
  ('spip-y7e-r9', 'spip-year-7-english-pre', 'Reading Part 2', 'Alexia wants a special necklace for her grandmother, to spend the whole day at the market, and to stay inside.', '{"source":"rwAnswers","accepted":["c"],"display":"C","status":"official"}', null, 1, 34),
  ('spip-y7e-r10', 'spip-year-7-english-pre', 'Reading Part 2', 'Ella wants objects from other countries, a second-hand book for the journey home, and a snack.', '{"source":"rwAnswers","accepted":["h"],"display":"H","status":"official"}', null, 1, 35),
  ('spip-y7e-r11', 'spip-year-7-english-pre', 'Reading Part 3', 'Peter enjoys mountain biking because', '{"source":"rwAnswers","accepted":["c"],"display":"C","status":"official"}', null, 1, 36),
  ('spip-y7e-r12', 'spip-year-7-english-pre', 'Reading Part 3', 'What does Peter say about cycling during his childhood?', '{"source":"rwAnswers","accepted":["c"],"display":"C","status":"official"}', null, 1, 37),
  ('spip-y7e-r13', 'spip-year-7-english-pre', 'Reading Part 3', 'Peter says he returned to cycling after several years', '{"source":"rwAnswers","accepted":["d"],"display":"D","status":"official"}', null, 1, 38),
  ('spip-y7e-r14', 'spip-year-7-english-pre', 'Reading Part 3', 'How does Peter feel about cycling now?', '{"source":"rwAnswers","accepted":["a"],"display":"A","status":"official"}', null, 1, 39),
  ('spip-y7e-r15', 'spip-year-7-english-pre', 'Reading Part 3', 'What would be a good introduction to this article?', '{"source":"rwAnswers","accepted":["b"],"display":"B","status":"official"}', null, 1, 40),
  ('spip-y7e-r16', 'spip-year-7-english-pre', 'Reading Part 4', 'A new life, gap 16', '{"source":"rwAnswers","accepted":["g"],"display":"G","status":"official"}', null, 1, 41),
  ('spip-y7e-r17', 'spip-year-7-english-pre', 'Reading Part 4', 'A new life, gap 17', '{"source":"rwAnswers","accepted":["e"],"display":"E","status":"official"}', null, 1, 42),
  ('spip-y7e-r18', 'spip-year-7-english-pre', 'Reading Part 4', 'A new life, gap 18', '{"source":"rwAnswers","accepted":["f"],"display":"F","status":"official"}', null, 1, 43),
  ('spip-y7e-r19', 'spip-year-7-english-pre', 'Reading Part 4', 'A new life, gap 19', '{"source":"rwAnswers","accepted":["b"],"display":"B","status":"official"}', null, 1, 44),
  ('spip-y7e-r20', 'spip-year-7-english-pre', 'Reading Part 4', 'A new life, gap 20', '{"source":"rwAnswers","accepted":["d"],"display":"D","status":"official"}', null, 1, 45),
  ('spip-y7e-w1', 'spip-year-7-english-pre', 'Writing', 'Write a card to Jo apologising for not being able to go to the birthday party, explaining why you cannot go, and saying what present you are sending.', '{"source":"aiGrade","display":"5-mark writing rubric: apology, reason, present, and language/format/word count","status":"writing_rubric"}', null, 5, 46)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  points = excluded.points,
  position = excluded.position;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
  ('spip-y7m-q1', 'spip-year-7-math-pre', 'Questions 1-6', 'Join pairs of decimals to make 1.', '{"source":"mathMultiPart","display":"0.62+0.38; 0.25+0.75; 0.19+0.81; 0.56+0.44","parts":[{"id":"p1","accepted":["0.62 + 0.38","0.38 + 0.62","0.62,0.38","0.38,0.62"],"points":0.5},{"id":"p2","accepted":["0.25 + 0.75","0.75 + 0.25","0.25,0.75","0.75,0.25"],"points":0.5},{"id":"p3","accepted":["0.19 + 0.81","0.81 + 0.19","0.19,0.81","0.81,0.19"],"points":0.5},{"id":"p4","accepted":["0.56 + 0.44","0.44 + 0.56","0.56,0.44","0.44,0.56"],"points":0.5}]}', null, 2, 1),
  ('spip-y7m-q2', 'spip-year-7-math-pre', 'Questions 1-6', 'Translate triangle A by 4 squares up and 2 squares left.', '{"source":"mathMultiPart","display":"2 left, 4 up","parts":[{"id":"dx","accepted":["-2"],"points":0.5},{"id":"dy","accepted":["4"],"points":0.5}]}', null, 1, 2),
  ('spip-y7m-q3', 'spip-year-7-math-pre', 'Questions 1-6', 'Draw a ring around the largest number in each pair.', '{"source":"mathMultiPart","display":"9810; half a million; 15 060; 25; -271","parts":[{"id":"r1","accepted":["9810"],"points":0.4},{"id":"r2","accepted":["half a million","500000","500,000"],"points":0.4},{"id":"r3","accepted":["15060","15 060","15,060"],"points":0.4},{"id":"r4","accepted":["25"],"points":0.4},{"id":"r5","accepted":["-271"],"points":0.4}]}', null, 2, 3),
  ('spip-y7m-q4', 'spip-year-7-math-pre', 'Questions 1-6', 'Write in figures: three hundredths.', '{"source":"mathMultiPart","display":"0.03","parts":[{"id":"answer","accepted":["0.03",".03","3/100"],"points":1}]}', null, 1, 4),
  ('spip-y7m-q5', 'spip-year-7-math-pre', 'Questions 1-6', 'Calculate 6.8 + 17.38.', '{"source":"mathMultiPart","display":"24.18","parts":[{"id":"answer","accepted":["24.18"],"points":1}]}', null, 1, 5),
  ('spip-y7m-q6', 'spip-year-7-math-pre', 'Questions 1-6', 'Write 1085 thousandths as a decimal.', '{"source":"mathMultiPart","display":"1.085","parts":[{"id":"answer","accepted":["1.085"],"points":1}]}', null, 1, 6),
  ('spip-y7m-q7', 'spip-year-7-math-pre', 'Questions 7-14', 'The digital scale shows 16 500 g. Show this mass on the kg scale.', '{"source":"mathMultiPart","display":"16.5 kg","parts":[{"id":"answer","accepted":["16.5 kg","16.5","16.5kg","16 1/2 kg"],"points":1}]}', null, 1, 7),
  ('spip-y7m-q8', 'spip-year-7-math-pre', 'Questions 7-14', 'The table shows the times for a race. Who was the third fastest runner and what was their time?', '{"source":"mathMultiPart","display":"Manjit, 14.5 seconds","parts":[{"id":"name","accepted":["manjit"],"points":1},{"id":"time","accepted":["14.5","14.50"],"points":1}]}', null, 2, 8),
  ('spip-y7m-q9', 'spip-year-7-math-pre', 'Questions 7-14', 'Tick the two patterns that can be made with the stamp.', '{"source":"mathMultiPart","display":"A, B","parts":[{"id":"selected","accepted":["a,b"],"points":2}]}', null, 2, 9),
  ('spip-y7m-q10', 'spip-year-7-math-pre', 'Questions 7-14', 'In the number 485 136, what is the value of the 4?', '{"source":"mathMultiPart","display":"400 000","parts":[{"id":"answer","accepted":["400000","400,000","four hundred thousand"],"points":1}]}', null, 1, 10),
  ('spip-y7m-q11', 'spip-year-7-math-pre', 'Questions 7-14', 'A train leaves at 08:00 and the journey takes 7 hours. Write the start and finish times.', '{"source":"mathMultiPart","display":"8 am; 3 pm","parts":[{"id":"start","accepted":["8 am","8am","08:00","8:00"],"points":1},{"id":"finish","accepted":["3 pm","3pm","15:00","3:00 pm"],"points":1}]}', null, 2, 11),
  ('spip-y7m-q12', 'spip-year-7-math-pre', 'Questions 7-14', 'Write in the missing numbers: 560 + ___ = 830; ___ + 2.3 = 7.8.', '{"source":"mathMultiPart","display":"270; 5.5","parts":[{"id":"a","accepted":["270"],"points":0.5},{"id":"b","accepted":["5.5","5 1/2","11/2"],"points":0.5}]}', null, 1, 12),
  ('spip-y7m-q13', 'spip-year-7-math-pre', 'Questions 7-14', 'Write the missing digits in the boxes.', '{"source":"mathMultiPart","display":"1; 9; 3; 7","parts":[{"id":"a","accepted":["1"],"points":0.5},{"id":"b","accepted":["9"],"points":0.5},{"id":"c","accepted":["3"],"points":0.5},{"id":"d","accepted":["7"],"points":0.5}]}', null, 2, 13),
  ('spip-y7m-q14', 'spip-year-7-math-pre', 'Questions 7-14', 'Draw a line to match each statement to its likelihood.', '{"source":"mathMultiPart","display":"multiple of 4 -> unlikely; 4 digits -> impossible; odd -> even chance","parts":[{"id":"matches","accepted":["digits4:impossible,odd:even","odd:even,digits4:impossible"],"points":2}]}', null, 2, 14),
  ('spip-y7m-q15', 'spip-year-7-math-pre', 'Questions 15-21', 'Complete the calculations: 30 × 50 = ___; 500 × 40 = ___.', '{"source":"mathMultiPart","display":"1500; 20 000","parts":[{"id":"a","accepted":["1500","1,500"],"points":1},{"id":"b","accepted":["20000","20,000","20 000"],"points":1}]}', null, 2, 15),
  ('spip-y7m-q16', 'spip-year-7-math-pre', 'Questions 15-21', 'What is 25% of 56?', '{"source":"mathMultiPart","display":"14","parts":[{"id":"answer","accepted":["14"],"points":1}]}', null, 1, 16),
  ('spip-y7m-q17', 'spip-year-7-math-pre', 'Questions 15-21', 'The sports club table shows pupils attending activities. Which pupils attended all three activities?', '{"source":"mathMultiPart","display":"Rajiv, Hassan, Youssef","parts":[{"id":"selected","accepted":["hassan,rajiv,youssef","hassan,youssef,rajiv","rajiv,hassan,youssef","rajiv,youssef,hassan","youssef,hassan,rajiv","youssef,rajiv,hassan"],"points":2}]}', null, 2, 17),
  ('spip-y7m-q18', 'spip-year-7-math-pre', 'Questions 15-21', 'Write the time shown on the clock, then write the time 2 hours 15 minutes later.', '{"source":"mathMultiPart","display":"10:47; 13:02","parts":[{"id":"a","accepted":["10:47","10.47"],"points":1},{"id":"b","accepted":["13:02","1:02 pm","1.02 pm"],"points":1}]}', null, 2, 18),
  ('spip-y7m-q19', 'spip-year-7-math-pre', 'Questions 15-21', 'Write the missing numbers in the multiplication grid.', '{"source":"mathMultiPart","display":"1.2; 0.4; 2.4; 2.8","parts":[{"id":"a","accepted":["1.2"],"points":0.5},{"id":"b","accepted":["0.4"],"points":0.5},{"id":"c","accepted":["2.4"],"points":0.5},{"id":"d","accepted":["2.8"],"points":0.5}]}', null, 2, 19),
  ('spip-y7m-q20', 'spip-year-7-math-pre', 'Questions 15-21', 'Write the missing numbers in the sequence.', '{"source":"mathMultiPart","display":"255; -45","parts":[{"id":"a","accepted":["255"],"points":1},{"id":"b","accepted":["-45"],"points":1}]}', null, 2, 20),
  ('spip-y7m-q21', 'spip-year-7-math-pre', 'Questions 15-21', 'Find the missing angles.', '{"source":"mathMultiPart","display":"33; 158","parts":[{"id":"a","accepted":["33","32","34"],"points":1},{"id":"b","accepted":["158","158 degrees"],"points":1}]}', null, 2, 21),
  ('spip-y7m-q22', 'spip-year-7-math-pre', 'Questions 22-30', 'Write in the missing digits to make the calculation correct.', '{"source":"mathMultiPart","display":"3.58 + 2.05 = 5.63","parts":[{"id":"top","accepted":["5"],"points":0.34},{"id":"bottomLeft","accepted":["2"],"points":0.33},{"id":"bottomRight","accepted":["5"],"points":0.33}]}', null, 1, 22),
  ('spip-y7m-q23', 'spip-year-7-math-pre', 'Questions 22-30', 'Write the missing number in each box.', '{"source":"mathMultiPart","display":"7450.3; 603.19","parts":[{"id":"a","accepted":["7450.3","7,450.3"],"points":1},{"id":"b","accepted":["603.19"],"points":1}]}', null, 2, 23),
  ('spip-y7m-q24', 'spip-year-7-math-pre', 'Questions 22-30', 'Use 26 x 15 = 390 to show how to work out 26 x 14.', '{"source":"mathMultiPart","display":"390 - 26 = 364","parts":[{"id":"answer","accepted":[],"normalizer":"keywords","keywords":[["390","26","364"]],"points":2,"reviewRecommended":false}]}', null, 2, 24),
  ('spip-y7m-q25', 'spip-year-7-math-pre', 'Questions 22-30', 'Put these values in order from smallest to largest: 0.65, 2/3, 0.57, 3/5.', '{"source":"mathMultiPart","display":"0.57, 3/5, 0.65, 2/3","parts":[{"id":"a","accepted":["0.57"],"points":0.25},{"id":"b","accepted":["3/5","0.6"],"points":0.25},{"id":"c","accepted":["0.65"],"points":0.25},{"id":"d","accepted":["2/3","0.666","0.667"],"points":0.25}]}', null, 1, 25),
  ('spip-y7m-q26', 'spip-year-7-math-pre', 'Questions 22-30', 'Write three numbers with a mode of 6 and a mean of 7.', '{"source":"mathMultiPart","display":"6, 6, 9","parts":[{"id":"a","accepted":["6"],"points":0.67},{"id":"b","accepted":["6"],"points":0.67},{"id":"c","accepted":["9"],"points":0.66}]}', null, 2, 26),
  ('spip-y7m-q27', 'spip-year-7-math-pre', 'Questions 22-30', 'Yuri says that 6/8 is larger than 3/4. Is Yuri correct? Use a calculation to explain.', '{"source":"mathMultiPart","display":"No, because 6/8 = 3/4","parts":[{"id":"answer","accepted":[],"normalizer":"keywords","keywords":[["no","6/8","3/4"],["no","equal"],["no","same"]],"points":2,"reviewRecommended":false}]}', null, 2, 27),
  ('spip-y7m-q28', 'spip-year-7-math-pre', 'Questions 22-30', 'Finn counts in steps of 0.3 starting at 1. What is the 10th number he says?', '{"source":"mathMultiPart","display":"3.7","parts":[{"id":"answer","accepted":["3.7"],"points":1}]}', null, 1, 28),
  ('spip-y7m-q29', 'spip-year-7-math-pre', 'Questions 22-30', 'Write 8/5 as a mixed number.', '{"source":"mathMultiPart","display":"1 3/5","parts":[{"id":"answer","accepted":["1 3/5","1.6","8/5"],"points":1}]}', null, 1, 29),
  ('spip-y7m-q30', 'spip-year-7-math-pre', 'Questions 22-30', 'Reflect the shaded shape in the mirror line.', '{"source":"mathMultiPart","display":"Correct reflected shape","parts":[{"id":"cells","accepted":["5-1,6-1,6-2,7-2,7-3,7-4"],"points":2}]}', null, 2, 30)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  points = excluded.points,
  position = excluded.position;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
  ('spip-y7s-q1', 'spip-year-7-science-pre', 'Questions 1-4', 'Question 1: Some materials are electrical conductors and others are electrical insulators. Complete the table about these materials.', '{"source":"mathMultiPart","display":"copper: electrical conductor; graphite: electrical conductor; plastic, rubber, wood: electrical insulator","parts":[{"id":"copper","accepted":["conductor","electrical conductor","a conductor","an electrical conductor"],"points":0.6},{"id":"graphite","accepted":["conductor","electrical conductor","a conductor","an electrical conductor"],"points":0.6},{"id":"plastic","accepted":["insulator","electrical insulator","an insulator","an electrical insulator"],"points":0.6},{"id":"rubber","accepted":["insulator","electrical insulator","an insulator","an electrical insulator"],"points":0.6},{"id":"wood","accepted":["insulator","electrical insulator","an insulator","an electrical insulator"],"points":0.6}],"scoreThresholds":[{"minCorrect":5,"points":3},{"minCorrect":3,"points":2},{"minCorrect":1,"points":1}]}', null, 3, 1),
  ('spip-y7s-q2', 'spip-year-7-science-pre', 'Questions 1-4', 'Question 2: Label the organs on the diagram of a human body.', '{"source":"mathMultiPart","display":"brain; heart; lung; stomach; kidney; small intestine","parts":[{"id":"brain","accepted":["brain"],"points":0.5},{"id":"heart","accepted":["heart"],"points":0.5},{"id":"kidney","accepted":["kidney","kidneys"],"points":0.5},{"id":"lungs","accepted":["lung","lungs"],"points":0.5},{"id":"stomach","accepted":["stomach"],"points":0.5},{"id":"intestines","accepted":["intestine","intestines","small intestine"],"points":0.5}],"scoreThresholds":[{"minCorrect":6,"points":3},{"minCorrect":4,"points":2},{"minCorrect":2,"points":1}]}', null, 3, 2),
  ('spip-y7s-q3', 'spip-year-7-science-pre', 'Questions 1-4', 'Question 3: Mike is exploring electrical circuits. The lamps are very dim. What can he do to make the lamps brighter?', '{"source":"mathMultiPart","display":"add another cell","parts":[{"id":"answer","accepted":["add another cell"],"points":1}]}', null, 1, 3),
  ('spip-y7s-q4a', 'spip-year-7-science-pre', 'Questions 1-4', 'Question 4(a): Blessy keeps the temperature of the water for each solid the same. Explain why.', '{"source":"mathMultiPart","display":"So it is a fair test because temperature affects how much solid dissolves.","parts":[{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["fair","test"],["temperature","affect","dissolv"],["same","compare"],["hotter","dissolv"],["colder","dissolv"],["different","amount"]],"reviewRecommended":true}],"status":"reviewRecommended"}', null, 1, 4),
  ('spip-y7s-q4b', 'spip-year-7-science-pre', 'Questions 1-4', 'Question 4(b): Blessy thinks it is a good idea to repeat her investigation. Explain why.', '{"source":"mathMultiPart","display":"Repeating makes the results more reliable and helps check for mistakes.","parts":[{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["reliable"],["accurate"],["check","mistake"],["average"]],"reviewRecommended":true}],"status":"reviewRecommended"}', null, 1, 5),
  ('spip-y7s-q4c', 'spip-year-7-science-pre', 'Questions 1-4', 'Question 4(c): Blessy has started to draw a bar chart of the results. Complete the bar chart. Include the scale on the y-axis, label on the y-axis, and the other three bars and their labels.', '{"source":"mathMultiPart","display":"scale 10, 20, 30; fertiliser 30 g; salt 8 g; baking powder 5 g","parts":[{"id":"scale_top","accepted":["30","30 g"],"points":0.25},{"id":"scale_middle","accepted":["20","20 g"],"points":0.25},{"id":"scale_bottom","accepted":["10","10 g"],"points":0.25},{"id":"solid_4","accepted":["fertiliser","fertilizer"],"points":0.25},{"id":"fertiliser","accepted":["30","30 g"],"points":0.5},{"id":"solid_5","accepted":["salt"],"points":0.25},{"id":"salt","accepted":["8","8 g"],"points":0.5},{"id":"solid_6","accepted":["baking powder"],"points":0.25},{"id":"baking_powder","accepted":["5","5 g"],"points":0.5}],"status":"reviewRecommended"}', null, 3, 6),
  ('spip-y7s-q4d', 'spip-year-7-science-pre', 'Questions 1-4', 'Question 4(d): Which solid is the most soluble in water?', '{"source":"mathMultiPart","display":"fertiliser","parts":[{"id":"answer","accepted":["fertiliser","fertilizer"],"points":1}]}', null, 1, 7),
  ('spip-y7s-q5a', 'spip-year-7-science-pre', 'Questions 5-8', 'Question 5(a): Use the information to draw a food chain. Draw arrows between the boxes to show the direction of energy flow.', '{"source":"mathMultiPart","display":"leaf -> caterpillar -> bird -> snake -> owl","parts":[{"id":"pos1","accepted":["leaf"],"points":0.4},{"id":"pos2","accepted":["caterpillar"],"points":0.4},{"id":"pos3","accepted":["bird"],"points":0.4},{"id":"pos4","accepted":["snake"],"points":0.4},{"id":"pos5","accepted":["owl"],"points":0.4}]}', null, 2, 8),
  ('spip-y7s-q5b', 'spip-year-7-science-pre', 'Questions 5-8', 'Question 5(b): Which living thing is the producer in this food chain?', '{"source":"mathMultiPart","display":"leaf","parts":[{"id":"answer","accepted":["leaf","plant","the leaf","tree"],"points":1}]}', null, 1, 9),
  ('spip-y7s-q6a', 'spip-year-7-science-pre', 'Questions 5-8', 'Question 6(a): Yuri wants to separate a mixture of salt, sand and water. What dissolves in stage B?', '{"source":"mathMultiPart","display":"salt","parts":[{"id":"answer","accepted":["salt"],"points":1}]}', null, 1, 10),
  ('spip-y7s-q6b', 'spip-year-7-science-pre', 'Questions 5-8', 'Question 6(b): What is substance X?', '{"source":"mathMultiPart","display":"salt","parts":[{"id":"answer","accepted":["salt","wet salt"],"points":1}]}', null, 1, 11),
  ('spip-y7s-q7a', 'spip-year-7-science-pre', 'Questions 5-8', 'Question 7(a): Complete Lily''s sentences. Choose from: centimetres, kilograms, newtons, seconds.', '{"source":"mathMultiPart","display":"Mass: kilograms; Weight: newtons; Force: newtons","parts":[{"id":"mass","accepted":["kilograms","kg"],"points":1},{"id":"weight","accepted":["newtons","newton"],"points":1},{"id":"force","accepted":["newtons","newton"],"points":1}]}', null, 3, 12),
  ('spip-y7s-q7b', 'spip-year-7-science-pre', 'Questions 5-8', 'Question 7(b): Choose the arrow that shows the direction of the force of gravity on Lily.', '{"source":"mathMultiPart","display":"down","parts":[{"id":"answer","accepted":["down"],"points":1}]}', null, 1, 13),
  ('spip-y7s-q8a', 'spip-year-7-science-pre', 'Questions 5-8', 'Question 8(a): Only one solid can be separated from water by filtration. Which one?', '{"source":"mathMultiPart","display":"C","parts":[{"id":"answer","accepted":["C"],"points":1}]}', null, 1, 14),
  ('spip-y7s-q8b', 'spip-year-7-science-pre', 'Questions 5-8', 'Question 8(b): There is a reversible change when solid A is added to water. Describe how you could reverse this change.', '{"source":"mathMultiPart","display":"Heat it, evaporate the water, or leave it in the Sun to get the solid back.","parts":[{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["evaporat"],["heat"],["sun"],["water","solid"],["crystal"]],"reviewRecommended":true}],"status":"reviewRecommended"}', null, 1, 15),
  ('spip-y7s-q8c', 'spip-year-7-science-pre', 'Questions 5-8', 'Question 8(c): Two of the solids have an irreversible change when added to water. Write the letter of one of these solids. Explain how you can tell from the results.', '{"source":"mathMultiPart","display":"D because it fizzes/forms gas, or E because the temperature changes/gets colder.","parts":[{"id":"letter","accepted":["D","E"],"points":1},{"id":"explanation","accepted":[],"points":1,"normalizer":"keywords","keywords":[["fizz"],["gas"],["bubble"],["colder"],["temperature","change"]],"reviewRecommended":true}],"status":"reviewRecommended"}', null, 2, 16),
  ('spip-y7s-q9a', 'spip-year-7-science-pre', 'Questions 9-12', 'Question 9(a): Mike must use the heart machine to stay alive. Explain what the heart machine does.', '{"source":"mathMultiPart","display":"It does the work of the heart: it pumps blood around the body, supplying oxygen and food/nutrients to organs.","parts":[{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["does","heart"],["place","heart"],["instead","heart"],["takes","heart"],["heart","normally"]],"reviewRecommended":true},{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["pump","blood"],["circulat","blood"]],"reviewRecommended":true},{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["oxygen"]],"reviewRecommended":true},{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["food"],["nutrient"]],"reviewRecommended":true},{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["organ"],["around","body"],["body"]],"reviewRecommended":true}],"status":"reviewRecommended"}', null, 2, 17),
  ('spip-y7s-q9b', 'spip-year-7-science-pre', 'Questions 9-12', 'Question 9(b): Mike takes the extra heart machine with him when he goes outside. Explain why Mike needs an extra heart machine.', '{"source":"mathMultiPart","display":"In case the first heart machine or its batteries stop working or break.","parts":[{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["break"],["stop","work"],["fail"],["backup"],["spare"],["battery"]],"reviewRecommended":true}],"status":"reviewRecommended"}', null, 1, 18),
  ('spip-y7s-q10', 'spip-year-7-science-pre', 'Questions 9-12', 'Question 10: Draw a line from the statement to the correct explanation.', '{"source":"mathMultiPart","display":"A rollercoaster is able to climb up the hill because its movement gives it the energy to get to the top of the hill.","parts":[{"id":"climb","accepted":["movement energy"],"points":1}]}', null, 1, 19),
  ('spip-y7s-q11a', 'spip-year-7-science-pre', 'Questions 9-12', 'Question 11(a): Glass, plastic and metal can be recycled. Write down the name of another material that can be recycled.', '{"source":"mathMultiPart","display":"paper, card/cardboard, cloth, books, magazines, batteries, or ink cartridges","parts":[{"id":"answer","accepted":["paper","cardboard","card","cloth","book","books","magazine","magazines","clothes","battery","batteries","ink cartridge","ink cartridges"],"points":1}]}', null, 1, 20),
  ('spip-y7s-q11b', 'spip-year-7-science-pre', 'Questions 9-12', 'Question 11(b): Complete the sentences about why the diaper cannot be recycled and how to reduce waste in the environment.', '{"source":"mathMultiPart","display":"It is dirty, toxic, or contains microbes; use a washable/reusable diaper, or compost a biodegradable one.","parts":[{"id":"cannot_recycle","accepted":[],"points":1,"normalizer":"keywords","keywords":[["dirty"],["waste"],["soiled"],["toxic"],["microbe"],["mixed","material"],["cannot","recycle"],["used"]],"reviewRecommended":true},{"id":"reduce_waste","accepted":[],"points":1,"normalizer":"keywords","keywords":[["reuse"],["wash"],["cloth"],["reusable"],["compost"],["biodegrad"]],"reviewRecommended":true}],"status":"reviewRecommended"}', null, 2, 21),
  ('spip-y7s-q12a', 'spip-year-7-science-pre', 'Questions 9-12', 'Question 12(a): Complete the sentences about sugar water. Choose from: insoluble, soluble, solution, sugar, water.', '{"source":"mathMultiPart","display":"solvent: water; solute: sugar; sugar is soluble","parts":[{"id":"solvent","accepted":["water"],"points":0.67},{"id":"solute","accepted":["sugar","soluble"],"points":0.67},{"id":"soluble","accepted":["soluble"],"points":0.66}]}', null, 2, 22),
  ('spip-y7s-q12b', 'spip-year-7-science-pre', 'Questions 9-12', 'Question 12(b): When sugar dissolves in water, is the sugar still in the water?', '{"source":"mathMultiPart","display":"yes","parts":[{"id":"answer","accepted":["yes"],"points":1}]}', null, 1, 23),
  ('spip-y7s-q13a', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 13(a): Pierre is testing which materials are electrical conductors. Put each instruction letter in the correct order.', '{"source":"mathMultiPart","display":"D, A, C, B","parts":[{"id":"pos1","accepted":["D"],"points":0.5},{"id":"pos2","accepted":["A"],"points":0.5},{"id":"pos3","accepted":["C"],"points":0.5},{"id":"pos4","accepted":["B"],"points":0.5}]}', null, 2, 24),
  ('spip-y7s-q13b', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 13(b): Pierre thinks one of his results is incorrect. He wants to test this material again. Which material does he test again?', '{"source":"mathMultiPart","display":"steel","parts":[{"id":"answer","accepted":["steel"],"points":1}]}', null, 1, 25),
  ('spip-y7s-q13c', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 13(c): Pierre makes a conclusion from his results. What conclusion does Pierre make?', '{"source":"mathMultiPart","display":"Metals conduct electricity and non-metals do not.","parts":[{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["metal","conduct"],["non","metal","not"],["plastic","stone","not"],["iron","lead","copper"]],"reviewRecommended":true}],"status":"reviewRecommended"}', null, 1, 26),
  ('spip-y7s-q14a', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 14(a): Aiko measures the volume of water collected from each tap. Write down the name of the apparatus she uses.', '{"source":"mathMultiPart","display":"measuring cylinder","parts":[{"id":"answer","accepted":["measuring cylinder","measuring cylinders","graduated cylinder"],"points":1}]}', null, 1, 27),
  ('spip-y7s-q14b', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 14(b): Aiko writes down the results. Complete her table of results.', '{"source":"mathMultiPart","display":"tap 1: 0.0 cm3; tap 2: 1.8 cm3; tap 3: 2.9 cm3; tap 4: 3.8 cm3; tap 5: 3.3 cm3","parts":[{"id":"tap1_volume","accepted":["0.0","0","0.0 cm3","0 cm3"],"points":0.33},{"id":"tap2_number","accepted":["2","tap 2"],"points":0.33},{"id":"tap3_volume","accepted":["2.9","2.9 cm3"],"points":0.33},{"id":"tap4_number","accepted":["4","tap 4"],"points":0.33},{"id":"tap4_volume","accepted":["3.8","3.8 cm3"],"points":0.34},{"id":"tap5_volume","accepted":["3.3","3.3 cm3"],"points":0.34}],"scoreThresholds":[{"minCorrect":6,"points":2},{"minCorrect":4,"points":1}]}', null, 2, 28),
  ('spip-y7s-q14c', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 14(c): There are drips from all the taps. One of the results is wrong. Circle the result that is wrong. Explain your answer.', '{"source":"mathMultiPart","display":"tap 1, because all taps drip but tap 1 has 0.0 cm3/no volume of water collected.","parts":[{"id":"choice","accepted":["tap 1"],"points":0.5},{"id":"explanation","accepted":[],"points":0.5,"normalizer":"keywords","keywords":[["all","tap","drip"],["0"],["no","water"],["no","volume"],["nothing","collected"],["other","volume"]],"reviewRecommended":true}],"status":"reviewRecommended"}', null, 1, 29),
  ('spip-y7s-q15a', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 15(a): Complete the sentence: When the toy bounces up, the upward force is _____ than the downward force.', '{"source":"mathMultiPart","display":"greater","parts":[{"id":"answer","accepted":["greater","larger","more","bigger","stronger"],"points":1}]}', null, 1, 30),
  ('spip-y7s-q15b', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 15(b): What does Jamila do to make the toy bounce faster?', '{"source":"mathMultiPart","display":"push on the spring more often","parts":[{"id":"answer","accepted":["push on the spring more often"],"points":1}]}', null, 1, 31),
  ('spip-y7s-q16a', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 16(a): Chen cannot use a sieve to separate the mixture of sand and copper sulfate. Explain why.', '{"source":"mathMultiPart","display":"The particles are too small or similar size, so both solids would pass through the sieve.","parts":[{"id":"answer","accepted":[],"points":1,"normalizer":"keywords","keywords":[["particle","small"],["same","size"],["both","pass"],["powder"]],"reviewRecommended":true}],"status":"reviewRecommended"}', null, 1, 32),
  ('spip-y7s-q16b', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 16(b): What substance does the residue contain?', '{"source":"mathMultiPart","display":"sand","parts":[{"id":"answer","accepted":["sand"],"points":1}]}', null, 1, 33),
  ('spip-y7s-q16c', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 16(c): What is the name of the filtrate?', '{"source":"mathMultiPart","display":"copper sulfate solution","parts":[{"id":"answer","accepted":["copper sulfate solution","copper sulphate solution","copper sulfate","copper sulphate","blue solution"],"points":1}]}', null, 1, 34),
  ('spip-y7s-q16d', 'spip-year-7-science-pre', 'Questions 13-16', 'Question 16(d): What colour is the filtrate?', '{"source":"mathMultiPart","display":"blue","parts":[{"id":"answer","accepted":["blue"],"points":1}]}', null, 1, 35)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  points = excluded.points,
  position = excluded.position;


insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
  ('mo1-q1', 'math-olympiad-1', 'Part I', 'What are the missing numbers?', '{"source":"mathMultiPart","display":"5, 7, 9","parts":[{"id":"a","accepted":["5"],"points":0.34},{"id":"b","accepted":["7"],"points":0.33},{"id":"c","accepted":["9"],"points":0.33}]}', null, 1, 1),
  ('mo1-q2', 'math-olympiad-1', 'Part I', 'Complete the number bond.', '{"source":"mathMultiPart","display":"3, 1","parts":[{"id":"top","accepted":["3"],"points":0.5},{"id":"bottom","accepted":["1"],"points":0.5}]}', null, 1, 2),
  ('mo1-q3', 'math-olympiad-1', 'Part I', 'There are 5 oranges. Add 3 more oranges.', '{"source":"mathMultiPart","display":"8, 8","parts":[{"id":"equation","accepted":["8"],"points":1},{"id":"total","accepted":["8"],"points":1}]}', null, 2, 3),
  ('mo1-q4', 'math-olympiad-1', 'Part I', 'There are 5 cakes. 2 cakes are burnt.', '{"source":"mathMultiPart","display":"3, 3","parts":[{"id":"equation","accepted":["3"],"points":1},{"id":"left","accepted":["3"],"points":1}]}', null, 2, 4),
  ('mo1-q5', 'math-olympiad-1', 'Part I', 'Choose the shape that matches the name: Square.', '{"source":"mathMultiPart","display":"Square","parts":[{"id":"answer","accepted":["upright-square"],"points":2,"normalizer":"text"}]}', null, 2, 5),
  ('mo1-q6', 'math-olympiad-1', 'Part II', 'Which triangle is 5th from the left? Which triangle is 3rd from the right?', '{"source":"mathMultiPart","display":"E, D","parts":[{"id":"a","accepted":["E"],"points":1},{"id":"b","accepted":["D"],"points":1}]}', null, 2, 6),
  ('mo1-q7', 'math-olympiad-1', 'Part II', 'Siti has 14 beads. She buys 2 more beads. How many beads does she have now?', '{"source":"mathMultiPart","display":"14 + 2 = 16; 16 beads","parts":[{"id":"first","accepted":["14"],"points":0.4},{"id":"operator","accepted":["+"],"points":0.4},{"id":"second","accepted":["2"],"points":0.4},{"id":"result","accepted":["16"],"points":0.4},{"id":"final","accepted":["16"],"points":0.4}]}', null, 2, 7),
  ('mo1-q8', 'math-olympiad-1', 'Part II', 'Compare the lengths of the pencils.', '{"source":"mathMultiPart","display":"B, A","parts":[{"id":"a","accepted":["B"],"points":1},{"id":"b","accepted":["A"],"points":1}]}', null, 2, 8),
  ('mo1-q9', 'math-olympiad-1', 'Part II', '1 more than 5 and 1 less than 7.', '{"source":"mathMultiPart","display":"6, 6","parts":[{"id":"a","accepted":["6"],"points":1},{"id":"b","accepted":["6"],"points":1}]}', null, 2, 9),
  ('mo1-q10', 'math-olympiad-1', 'Part II', 'The graph shows the books on Meiling''s bookshelf.', '{"source":"mathMultiPart","display":"7; English Literature and Bedtime story; 3; 17","parts":[{"id":"a","accepted":["7"],"points":0.75},{"id":"b1","accepted":["English Literature","English"],"points":0.38},{"id":"b2","accepted":["Bedtime story","Bedtime"],"points":0.37},{"id":"c","accepted":["3"],"points":0.75},{"id":"d","accepted":["17"],"points":0.75}]}', null, 3, 10),
  ('mo1-q11', 'math-olympiad-1', 'Part III', 'Subtract using base-ten blocks.', '{"source":"mathMultiPart","display":"4, 14, 24","parts":[{"id":"a","accepted":["4"],"points":0.67},{"id":"b","accepted":["14"],"points":0.67},{"id":"c","accepted":["24"],"points":0.66}]}', null, 2, 11),
  ('mo1-q12', 'math-olympiad-1', 'Part III', 'There are groups of 4 triangles.', '{"source":"mathMultiPart","display":"2, 8","parts":[{"id":"groups","accepted":["2"],"points":1},{"id":"total","accepted":["8"],"points":1}]}', null, 2, 12),
  ('mo1-q13', 'math-olympiad-1', 'Part III', 'Share 6 pears equally among 2 children.', '{"source":"mathMultiPart","display":"3","parts":[{"id":"each","accepted":["3"],"points":2}]}', null, 2, 13),
  ('mo1-q14', 'math-olympiad-1', 'Part III', 'Uncle Tam and family came to visit at what time?', '{"source":"mathMultiPart","display":"10:30","parts":[{"id":"time","accepted":["10:30","10.30","10 30"],"points":2,"normalizer":"time"}]}', null, 2, 14),
  ('mo1-q15', 'math-olympiad-1', 'Part III', 'Subtract.', '{"source":"mathMultiPart","display":"14, 14, 46, 46","parts":[{"id":"a1","accepted":["14"],"points":0.75},{"id":"a2","accepted":["14"],"points":0.75},{"id":"b1","accepted":["46"],"points":0.75},{"id":"b2","accepted":["46"],"points":0.75}]}', null, 3, 15)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  points = excluded.points,
  position = excluded.position;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
  ('mo2-q1', 'math-olympiad-2', 'Part I', 'Write the following in numerals.', '{"source":"mathMultiPart","display":"682, 970","parts":[{"id":"a","accepted":["682"],"points":1},{"id":"b","accepted":["970"],"points":1}]}', null, 2, 1),
  ('mo2-q2', 'math-olympiad-2', 'Part I', 'Cheryl had 923 marbles. She gave 53 of the marbles to Norman. How many marbles did Cheryl have left?', '{"source":"mathMultiPart","display":"870","parts":[{"id":"answer","accepted":["870"],"points":1}]}', null, 1, 2),
  ('mo2-q3', 'math-olympiad-2', 'Part I', 'Hui En sold 156 muffins during a school carnival. Latifah sold 308 muffins. How many more muffins did Latifah sell?', '{"source":"mathMultiPart","display":"152","parts":[{"id":"answer","accepted":["152"],"points":2}]}', null, 2, 3),
  ('mo2-q4', 'math-olympiad-2', 'Part I', 'Subtract.', '{"source":"mathMultiPart","display":"267, 477","parts":[{"id":"a","accepted":["267"],"points":1},{"id":"b","accepted":["477"],"points":1}]}', null, 2, 4),
  ('mo2-q5', 'math-olympiad-2', 'Part I', 'Mr Chen had 771 oranges at his fruit stall. He sold 345 oranges in the afternoon. How many oranges did he have left?', '{"source":"mathMultiPart","display":"426","parts":[{"id":"answer","accepted":["426"],"points":2}]}', null, 2, 5),
  ('mo2-q6', 'math-olympiad-2', 'Part II', 'There are 8 flowers on each stalk. There are 3 stalks.', '{"source":"mathMultiPart","display":"24, 24","parts":[{"id":"a","accepted":["24"],"points":1},{"id":"b","accepted":["24"],"points":1}]}', null, 2, 6),
  ('mo2-q7', 'math-olympiad-2', 'Part II', 'Divide.', '{"source":"mathMultiPart","display":"8, 9, 6, 6, 9, 10","parts":[{"id":"a","accepted":["8"],"points":0.5},{"id":"b","accepted":["9"],"points":0.5},{"id":"c","accepted":["6"],"points":0.5},{"id":"d","accepted":["6"],"points":0.5},{"id":"e","accepted":["9"],"points":0.5},{"id":"f","accepted":["10"],"points":0.5}]}', null, 3, 7),
  ('mo2-q8', 'math-olympiad-2', 'Part II', 'Pencil A is 6 cm. Pencil B is 11 cm.', '{"source":"mathMultiPart","display":"A, 5","parts":[{"id":"a","accepted":["A","Pencil A"],"points":1},{"id":"b","accepted":["5","5 cm"],"points":1}]}', null, 2, 8),
  ('mo2-q9', 'math-olympiad-2', 'Part II', 'The total mass of a table and a chair is 22 kg. The mass of the chair is 10 kg. What is the mass of the table?', '{"source":"mathMultiPart","display":"12","parts":[{"id":"answer","accepted":["12","12 kg"],"points":2}]}', null, 2, 9),
  ('mo2-q10', 'math-olympiad-2', 'Part II', 'Mrs Lee left the house with $120. She had $70 left after buying groceries. How much did her groceries cost?', '{"source":"mathMultiPart","display":"50","parts":[{"id":"answer","accepted":["50","$50"],"points":2}]}', null, 2, 10),
  ('mo2-q11', 'math-olympiad-2', 'Part III', 'Circle the figures shown that are one-quarter shaded.', '{"source":"mathMultiPart","display":"b-c","parts":[{"id":"answer","accepted":["b-c"],"points":1}]}', null, 1, 11),
  ('mo2-q12', 'math-olympiad-2', 'Part III', 'Fill in the blanks with the correct time.', '{"source":"mathMultiPart","display":"9.00 p.m., 4.30 p.m.","parts":[{"id":"a","accepted":["9.00 p.m.","9:00 pm","9 pm"],"points":1,"normalizer":"time"},{"id":"b","accepted":["4.30 p.m.","4:30 pm","4.30 pm"],"points":1,"normalizer":"time"}]}', null, 2, 12),
  ('mo2-q13', 'math-olympiad-2', 'Part III', 'Container A holds ___ water than Container B.', '{"source":"mathMultiPart","display":"less","parts":[{"id":"answer","accepted":["less"],"points":2}]}', null, 2, 13),
  ('mo2-q14', 'math-olympiad-2', 'Part III', 'The pictograph shows pupils'' favourite colours.', '{"source":"mathMultiPart","display":"4, 3, 2, red, yellow, 21","parts":[{"id":"a","accepted":["4"],"points":0.5},{"id":"b","accepted":["3"],"points":0.5},{"id":"c","accepted":["2"],"points":0.5},{"id":"d","accepted":["red"],"points":0.5},{"id":"e","accepted":["yellow"],"points":0.5},{"id":"f","accepted":["21"],"points":0.5}]}', null, 3, 14),
  ('mo2-q15', 'math-olympiad-2', 'Part III', 'Name the shape of each shaded face.', '{"source":"mathMultiPart","display":"rectangle, triangle","parts":[{"id":"a","accepted":["rectangle"],"points":1},{"id":"b","accepted":["triangle"],"points":1}]}', null, 2, 15),
  ('mo3-q1', 'math-olympiad-3', 'Part I', 'Fill in the blanks.', '{"source":"mathMultiPart","display":"7000, 800","parts":[{"id":"a","accepted":["7000"],"points":0.5},{"id":"b","accepted":["800"],"points":0.5}]}', null, 1, 1),
  ('mo3-q2', 'math-olympiad-3', 'Part I', 'Mr Ravi gave $3985 to his wife and $468 to his son. He was left with $2790.', '{"source":"mathMultiPart","display":"3517, 7243","parts":[{"id":"a","accepted":["3517","$3517"],"points":1},{"id":"b","accepted":["7243","$7243"],"points":1}]}', null, 2, 2),
  ('mo3-q3', 'math-olympiad-3', 'Part I', 'Multiply the following.', '{"source":"mathMultiPart","display":"498, 665, 768, 261","parts":[{"id":"a","accepted":["498"],"points":0.75},{"id":"b","accepted":["665"],"points":0.75},{"id":"c","accepted":["768"],"points":0.75},{"id":"d","accepted":["261"],"points":0.75}]}', null, 3, 3),
  ('mo3-q4', 'math-olympiad-3', 'Part I', 'Fill in the blanks.', '{"source":"mathMultiPart","display":"4, 5, 6, 10","parts":[{"id":"a","accepted":["4"],"points":0.5},{"id":"b","accepted":["5"],"points":0.5},{"id":"c","accepted":["6"],"points":0.5},{"id":"d","accepted":["10"],"points":0.5}]}', null, 2, 4),
  ('mo3-q5', 'math-olympiad-3', 'Part I', '3 boxes contained 35 buttons each. The buttons were sewn equally onto 7 shirts. How many buttons were sewn on each shirt?', '{"source":"mathMultiPart","display":"15","parts":[{"id":"answer","accepted":["15"],"points":2}]}', null, 2, 5),
  ('mo3-q6', 'math-olympiad-3', 'Part II', 'A dress costs $45.85. It costs $9.60 less than a coat.', '{"source":"mathMultiPart","display":"55.45, 101.30","parts":[{"id":"a","accepted":["55.45","$55.45"],"points":1},{"id":"b","accepted":["101.30","101.3","$101.30","$101.3"],"points":1}]}', null, 2, 6),
  ('mo3-q7', 'math-olympiad-3', 'Part II', 'Convert the following to centimetres or metres.', '{"source":"mathMultiPart","display":"620, 3150","parts":[{"id":"a","accepted":["620"],"points":1},{"id":"b","accepted":["3150"],"points":1}]}', null, 2, 7),
  ('mo3-q8', 'math-olympiad-3', 'Part II', 'Jack is 1 m 46 cm tall. His father is 27 cm taller than he.', '{"source":"mathMultiPart","display":"1 m 73 cm, 3 m 19 cm","parts":[{"id":"a","accepted":["1 m 73 cm","1m73cm","173 cm"],"points":1},{"id":"b","accepted":["3 m 19 cm","3m19cm","319 cm"],"points":1}]}', null, 2, 8),
  ('mo3-q9', 'math-olympiad-3', 'Part II', 'The total mass of 6 apples and a durian is 2 kg 400 g. The mass of the durian is 1 kg 500 g. The apples are of the same mass.', '{"source":"mathMultiPart","display":"900 g, 150 g","parts":[{"id":"a","accepted":["900 g","900g"],"points":1},{"id":"b","accepted":["150 g","150g"],"points":1}]}', null, 2, 9),
  ('mo3-q10', 'math-olympiad-3', 'Part II', 'A mug can hold 1200 ml of water. If the mug can hold 6 times as much water as a cup, how much water can the cup hold?', '{"source":"mathMultiPart","display":"200 ml","parts":[{"id":"answer","accepted":["200 ml","200ml","200"],"points":2}]}', null, 2, 10),
  ('mo3-q11', 'math-olympiad-3', 'Part III', 'The bar graph shows the number of books five pupils read in a year.', '{"source":"mathMultiPart","display":"15, Betty, Mike, 625, 120","parts":[{"id":"a","accepted":["15"],"points":0.6},{"id":"b","accepted":["Betty"],"points":0.6},{"id":"c","accepted":["Mike"],"points":0.6},{"id":"d","accepted":["625"],"points":0.6},{"id":"e","accepted":["120"],"points":0.6}]}', null, 3, 11),
  ('mo3-q12', 'math-olympiad-3', 'Part III', 'Fill in the blanks to make 1 whole.', '{"source":"mathMultiPart","display":"1/5, 1/10","parts":[{"id":"a","accepted":["1/5"],"points":1},{"id":"b","accepted":["1/10"],"points":1}]}', null, 2, 12),
  ('mo3-q13', 'math-olympiad-3', 'Part III', 'Find the equivalent time.', '{"source":"mathMultiPart","display":"3, 10, 1, 55","parts":[{"id":"a_hours","accepted":["3"],"points":0.5},{"id":"a_minutes","accepted":["10"],"points":0.5},{"id":"b_hours","accepted":["1"],"points":0.5},{"id":"b_minutes","accepted":["55"],"points":0.5}]}', null, 2, 13),
  ('mo3-q14', 'math-olympiad-3', 'Part III', 'Choose the line that is parallel to the one shown.', '{"source":"mathMultiPart","display":"parallel","parts":[{"id":"answer","accepted":["parallel"],"points":1}]}', null, 1, 14),
  ('mo3-q15', 'math-olympiad-3', 'Part III', 'Find the perimeter of the figure.', '{"source":"mathMultiPart","display":"51","parts":[{"id":"answer","accepted":["51","51 cm"],"points":2}]}', null, 2, 15),
  ('mo4-q1', 'math-olympiad-4', 'Part I', 'Write the following in numerals.', '{"source":"mathMultiPart","display":"12009, 63045","parts":[{"id":"a","accepted":["12009"],"points":0.5},{"id":"b","accepted":["63045"],"points":0.5}]}', null, 1, 1),
  ('mo4-q2', 'math-olympiad-4', 'Part I', 'Fill in the blanks.', '{"source":"mathMultiPart","display":"560, 9700, 13000","parts":[{"id":"a","accepted":["560"],"points":0.67},{"id":"b","accepted":["9700"],"points":0.67},{"id":"c","accepted":["13000"],"points":0.66}]}', null, 2, 2),
  ('mo4-q3', 'math-olympiad-4', 'Part I', 'Multiply the following.', '{"source":"mathMultiPart","display":"1230, 1512","parts":[{"id":"a","accepted":["1230"],"points":0.5},{"id":"b","accepted":["1512"],"points":0.5}]}', null, 1, 3),
  ('mo4-q4', 'math-olympiad-4', 'Part I', 'Christine and David have stickers. Christine has 5 times as many as David. David has 172 stickers.', '{"source":"mathMultiPart","display":"860, 1032","parts":[{"id":"a","accepted":["860"],"points":1},{"id":"b","accepted":["1032"],"points":1}]}', null, 2, 4),
  ('mo4-q5', 'math-olympiad-4', 'Part I', 'Complete the table for Shuli, James, and Ken, then answer the questions.', '{"source":"mathMultiPart","display":"Shuli: 9 y 6 m, 146 cm, 39 kg; James: 10 y 1 m, 151 cm, 42 kg; Ken: 8 y 8 m, 138 cm, 37 kg; 7 months, 10 months, 13 cm, 2 kg, 435 cm, 118 kg","parts":[{"id":"shuli_age","accepted":["9 y 6 m","9 yr 6 mth","9 years 6 months","9y 6m"],"points":0.2},{"id":"shuli_height","accepted":["146 cm","146"],"points":0.2},{"id":"shuli_mass","accepted":["39 kg","39"],"points":0.2},{"id":"james_age","accepted":["10 y 1 m","10 yr 1 mth","10 years 1 month","10y 1m"],"points":0.2},{"id":"james_height","accepted":["151 cm","151"],"points":0.2},{"id":"james_mass","accepted":["42 kg","42"],"points":0.2},{"id":"ken_age","accepted":["8 y 8 m","8 yr 8 mth","8 years 8 months","8y 8m"],"points":0.2},{"id":"ken_height","accepted":["138 cm","138"],"points":0.2},{"id":"ken_mass","accepted":["37 kg","37"],"points":0.2},{"id":"a","accepted":["7 months","7 mth","7"],"points":0.2},{"id":"b","accepted":["10 months","10 mth","10"],"points":0.2},{"id":"c","accepted":["13 cm","13"],"points":0.2},{"id":"d","accepted":["2 kg","2"],"points":0.2},{"id":"e","accepted":["435 cm","435"],"points":0.2},{"id":"f","accepted":["118 kg","118"],"points":0.2}]}', null, 3, 5),
  ('mo4-q6', 'math-olympiad-4', 'Part II', 'The line graph shows shirts sold from Monday to Saturday.', '{"source":"mathMultiPart","display":"35, Monday, 10, 600, 90","parts":[{"id":"a","accepted":["35"],"points":0.6},{"id":"b","accepted":["Monday","Mon"],"points":0.6},{"id":"c","accepted":["10"],"points":0.6},{"id":"d","accepted":["600","$600"],"points":0.6},{"id":"e","accepted":["90"],"points":0.6}]}', null, 3, 6),
  ('mo4-q7', 'math-olympiad-4', 'Part II', 'Arrange the fractions from smallest to greatest.', '{"source":"mathMultiPart","display":"2, 3, 1, 4, 4, 1, 2, 3","parts":[{"id":"a_3_8","accepted":["2"],"points":0.25},{"id":"a_5_12","accepted":["3"],"points":0.25},{"id":"a_1_4","accepted":["1"],"points":0.25},{"id":"a_5_6","accepted":["4"],"points":0.25},{"id":"b_5_6","accepted":["4"],"points":0.25},{"id":"b_1_12","accepted":["1"],"points":0.25},{"id":"b_2_3","accepted":["2"],"points":0.25},{"id":"b_7_9","accepted":["3"],"points":0.25}]}', null, 2, 7),
  ('mo4-q8', 'math-olympiad-4', 'Part II', 'Solve each of the following.', '{"source":"mathMultiPart","display":"5, 12","parts":[{"id":"a","accepted":["5"],"points":1},{"id":"b","accepted":["12"],"points":1}]}', null, 2, 8),
  ('mo4-q9', 'math-olympiad-4', 'Part II', 'Fill in the blanks in the direction table.', '{"source":"mathMultiPart","display":"North, East, 315, 45","parts":[{"id":"a","accepted":["North"],"points":0.5},{"id":"b","accepted":["East"],"points":0.5},{"id":"c","accepted":["315","315°"],"points":0.5},{"id":"d","accepted":["45","45°"],"points":0.5}]}', null, 2, 9),
  ('mo4-q10', 'math-olympiad-4', 'Part II', 'The figure is made up of two squares. Find DE.', '{"source":"mathMultiPart","display":"4","parts":[{"id":"answer","accepted":["4","4 cm"],"points":2}]}', null, 2, 10),
  ('mo4-q11', 'math-olympiad-4', 'Part III', 'Fill in the blanks with the missing decimals.', '{"source":"mathMultiPart","display":"0.008, 0.06","parts":[{"id":"a","accepted":["0.008"],"points":1},{"id":"b","accepted":["0.06"],"points":1}]}', null, 2, 11),
  ('mo4-q12', 'math-olympiad-4', 'Part III', 'Jim cycled from his home to the market and then to his school.', '{"source":"mathMultiPart","display":"13.13","parts":[{"id":"answer","accepted":["13.13","13 13/100"],"points":2}]}', null, 2, 12),
  ('mo4-q13', 'math-olympiad-4', 'Part III', 'Write down the times using the 12-hour and 24-hour clocks.', '{"source":"mathMultiPart","display":"10:45, 22:45, 1:35 a.m., 1:35 p.m.","parts":[{"id":"a","accepted":["10:45","10.45"],"points":0.5,"normalizer":"time"},{"id":"b","accepted":["22:45","22.45"],"points":0.5,"normalizer":"time"},{"id":"c","accepted":["1:35 a.m.","1.35 a.m.","1:35 am"],"points":0.5,"normalizer":"time"},{"id":"d","accepted":["1:35 p.m.","1.35 p.m.","1:35 pm"],"points":0.5,"normalizer":"time"}]}', null, 2, 13),
  ('mo4-q14', 'math-olympiad-4', 'Part III', 'Find the perimeter and area of the figure.', '{"source":"mathMultiPart","display":"48 cm, 119 cm2","parts":[{"id":"a","accepted":["48 cm","48"],"points":1},{"id":"b","accepted":["119 cm2","119 cm²","119"],"points":1}]}', null, 2, 14),
  ('mo4-q15', 'math-olympiad-4', 'Part III', 'Complete the other half of each symmetric figure.', '{"source":"mathMultiPart","display":"correct","parts":[{"id":"answer","accepted":["correct"],"points":2}]}', null, 2, 15),
  ('mo5-q1', 'math-olympiad-5', 'Part I', 'Write the following in words.', '{"source":"mathMultiPart","display":"three million two thousand, four million eighteen thousand","parts":[{"id":"a","accepted":["three million two thousand"],"points":1},{"id":"b","accepted":["four million eighteen thousand"],"points":1}]}', null, 2, 1),
  ('mo5-q2', 'math-olympiad-5', 'Part I', 'Calculate the following.', '{"source":"mathMultiPart","display":"30, 49, 22, 55, 12, 35","parts":[{"id":"a","accepted":["30"],"points":0.5},{"id":"b","accepted":["49"],"points":0.5},{"id":"c","accepted":["22"],"points":0.5},{"id":"d","accepted":["55"],"points":0.5},{"id":"e","accepted":["12"],"points":0.5},{"id":"f","accepted":["35"],"points":0.5}]}', null, 3, 2),
  ('mo5-q3', 'math-olympiad-5', 'Part I', 'Divide the following.', '{"source":"mathMultiPart","display":"3, 3, 70","parts":[{"id":"a","accepted":["3"],"points":0.67},{"id":"b","accepted":["3"],"points":0.67},{"id":"c","accepted":["70"],"points":0.66}]}', null, 2, 3),
  ('mo5-q4', 'math-olympiad-5', 'Part I', 'Mr Siva bought 132 packets of balloons from a shop. There were 9 balloons in each packet. How many balloons did he buy altogether?', '{"source":"mathMultiPart","display":"1188","parts":[{"id":"answer","accepted":["1188"],"points":1}]}', null, 1, 4),
  ('mo5-q5', 'math-olympiad-5', 'Part I', 'The diagram shows a rectangle. Find the perimeter and area.', '{"source":"mathMultiPart","display":"3 1/4 cm, 21/32 cm2","parts":[{"id":"a","accepted":["3 1/4 cm","3.25 cm","13/4 cm","3 1/4","3.25","13/4"],"points":1},{"id":"b","accepted":["21/32 cm2","21/32 cm²","21/32"],"points":1}]}', null, 2, 5),
  ('mo5-q6', 'math-olympiad-5', 'Part II', 'Find the shaded area of the rectangle.', '{"source":"mathMultiPart","display":"120 cm2","parts":[{"id":"answer","accepted":["120 cm2","120 cm²","120"],"points":2}]}', null, 2, 6),
  ('mo5-q7', 'math-olympiad-5', 'Part II', 'Fill in the blanks.', '{"source":"mathMultiPart","display":"75, 12","parts":[{"id":"a","accepted":["75"],"points":0.5},{"id":"b","accepted":["12"],"points":0.5}]}', null, 1, 7),
  ('mo5-q8', 'math-olympiad-5', 'Part II', 'Hakim can write 25 cards in 150 min. How long will he take to write 27 cards?', '{"source":"mathMultiPart","display":"162","parts":[{"id":"answer","accepted":["162","162 min"],"points":2}]}', null, 2, 8),
  ('mo5-q9', 'math-olympiad-5', 'Part II', 'Find the unknown marked angles.', '{"source":"mathMultiPart","display":"22, 125","parts":[{"id":"a","accepted":["22","22°"],"points":1},{"id":"b","accepted":["125","125°"],"points":1}]}', null, 2, 9),
  ('mo5-q10', 'math-olympiad-5', 'Part II', 'Divide the following.', '{"source":"mathMultiPart","display":"4.54, 0.291, 1.54, 1.9","parts":[{"id":"a","accepted":["4.54"],"points":0.75},{"id":"b","accepted":["0.291"],"points":0.75},{"id":"c","accepted":["1.54"],"points":0.75},{"id":"d","accepted":["1.9"],"points":0.75}]}', null, 3, 10),
  ('mo5-q11', 'math-olympiad-5', 'Part III', 'There are 75 animals at a pet show. 18 are dogs, 36 are cats and the rest are rabbits.', '{"source":"mathMultiPart","display":"48%, 28%","parts":[{"id":"a","accepted":["48%","48"],"points":1},{"id":"b","accepted":["28%","28"],"points":1}]}', null, 2, 11),
  ('mo5-q12', 'math-olympiad-5', 'Part III', 'Jean has 2 bottles of 1.5 l milk to be divided equally into 6 cups. What is the volume in each cup? Express your answer in ml.', '{"source":"mathMultiPart","display":"500 ml","parts":[{"id":"answer","accepted":["500 ml","500ml","500"],"points":2}]}', null, 2, 12),
  ('mo5-q13', 'math-olympiad-5', 'Part III', 'The figure is not drawn to scale. Find ∠a and ∠b.', '{"source":"mathMultiPart","display":"35, 40","parts":[{"id":"a","accepted":["35","35°"],"points":1},{"id":"b","accepted":["40","40°"],"points":1}]}', null, 2, 13),
  ('mo5-q14', 'math-olympiad-5', 'Part III', 'The trapezium is not drawn to scale. Find the unknown marked angle.', '{"source":"mathMultiPart","display":"120","parts":[{"id":"b","accepted":["120","120°"],"points":2}]}', null, 2, 14),
  ('mo5-q15', 'math-olympiad-5', 'Part III', 'Find the height of the cuboid. Volume = 672 cm³, length = 12 cm, width = 8 cm.', '{"source":"mathMultiPart","display":"7","parts":[{"id":"answer","accepted":["7","7 cm"],"points":2}]}', null, 2, 15),
  ('mo6-q1', 'math-olympiad-6', 'Part I', 'Simplify the following expressions.', '{"source":"mathMultiPart","display":"9d, 3m, 7n, 8p, k + 2, 5g + 9","parts":[{"id":"a","accepted":["9d"],"points":0.34},{"id":"b","accepted":["3m"],"points":0.34},{"id":"c","accepted":["7n"],"points":0.33},{"id":"d","accepted":["8p"],"points":0.33},{"id":"e","accepted":["k + 2","k+2"],"points":0.33},{"id":"f","accepted":["5g + 9","5g+9"],"points":0.33}]}', null, 2, 1),
  ('mo6-q2', 'math-olympiad-6', 'Part I', 'Find the values of the following expressions when n = 3.', '{"source":"mathMultiPart","display":"1, 2, 3, 13","parts":[{"id":"a","accepted":["1"],"points":0.5},{"id":"b","accepted":["2"],"points":0.5},{"id":"c","accepted":["3"],"points":0.5},{"id":"d","accepted":["13"],"points":0.5}]}', null, 2, 2),
  ('mo6-q3', 'math-olympiad-6', 'Part I', 'ABCG is a rhombus. ACDE is a rectangle and CGE is a diagonal of the rectangle. Find ∠ABC.', '{"source":"mathMultiPart","display":"72","parts":[{"id":"answer","accepted":["72","72°"],"points":2}]}', null, 2, 3),
  ('mo6-q4', 'math-olympiad-6', 'Part I', 'ABCD is a trapezium in which AD // BC and EC = ED. Find ∠EDC.', '{"source":"mathMultiPart","display":"43","parts":[{"id":"answer","accepted":["43","43°"],"points":2}]}', null, 2, 4),
  ('mo6-q5', 'math-olympiad-6', 'Part I', 'How many faces and edges are there in the solid below?', '{"source":"mathMultiPart","display":"6, 12","parts":[{"id":"faces","accepted":["6"],"points":1},{"id":"edges","accepted":["12"],"points":1}]}', null, 2, 5),
  ('mo6-q6', 'math-olympiad-6', 'Part II', 'Identify the solid that can be formed from the net shown below, then find the surface area of the solid.', '{"source":"mathMultiPart","display":"triangular prism, 104","parts":[{"id":"a","accepted":["triangular prism"],"points":1},{"id":"b","accepted":["104","104 cm2","104 cm²"],"points":1}]}', null, 2, 6),
  ('mo6-q7', 'math-olympiad-6', 'Part II', 'The table shows the length of 3 pieces of ribbon. Ribbon A is 2 3/4 cm, Ribbon B is 9 5/12 cm, and Ribbon C is 10 3/4 cm. Express answers as fractions in their simplest form.', '{"source":"mathMultiPart","display":"12 1/6 cm, 22 11/12 cm","parts":[{"id":"a","accepted":["12 1/6 cm","12 1/6","73/6 cm","73/6"],"points":1},{"id":"b","accepted":["22 11/12 cm","22 11/12","275/12 cm","275/12"],"points":1}]}', null, 2, 7),
  ('mo6-q8', 'math-olympiad-6', 'Part II', 'The figure below shows a rectangular carpet. Find the perimeter of the carpet as a fraction in cm.', '{"source":"mathMultiPart","display":"136 4/15 cm","parts":[{"id":"answer","accepted":["136 4/15 cm","136 4/15","2044/15 cm","2044/15"],"points":2}]}', null, 2, 8),
  ('mo6-q9', 'math-olympiad-6', 'Part II', 'Fill in the blanks.', '{"source":"mathMultiPart","display":"51, 25, 40","parts":[{"id":"a","accepted":["51"],"points":1},{"id":"b1","accepted":["25"],"points":0.5},{"id":"b2","accepted":["40"],"points":0.5}]}', null, 2, 9),
  ('mo6-q10', 'math-olympiad-6', 'Part II', 'Aminah bought a dress for $18. The usual price of the dress was $20. What was the percentage discount Aminah received?', '{"source":"mathMultiPart","display":"10%","parts":[{"id":"answer","accepted":["10%","10"],"points":2}]}', null, 2, 10),
  ('mo6-q11', 'math-olympiad-6', 'Part III', 'The distance of PQ to the distance of QR was in the ratio 1 : 2. Jack took 2 h to cycle from P to Q. From Q to R, he increased his average speed by 5 km/h.', '{"source":"mathMultiPart","display":"12 h, 15 km/h","parts":[{"id":"a","accepted":["12 h","12"],"points":1},{"id":"b","accepted":["15 km/h","15 kmh","15"],"points":1}]}', null, 2, 11),
  ('mo6-q12', 'math-olympiad-6', 'Part III', 'Find the area of the three-quarter circle. Take π = 3.14. Give your answer correct to the nearest whole number.', '{"source":"mathMultiPart","display":"191","parts":[{"id":"answer","accepted":["191","191 cm2","191 cm²"],"points":2}]}', null, 2, 12),
  ('mo6-q13', 'math-olympiad-6', 'Part III', 'The bar graph shows the number of pupils who visited the school library from Monday to Friday.', '{"source":"mathMultiPart","display":"50, 66.67%, 190, 1250","parts":[{"id":"a","accepted":["50"],"points":0.5},{"id":"b","accepted":["66.67%","66.67","66 2/3%","66 2/3"],"points":0.5},{"id":"c","accepted":["190"],"points":0.5},{"id":"d","accepted":["1250"],"points":0.5}]}', null, 2, 13),
  ('mo6-q14', 'math-olympiad-6', 'Part III', 'The figure shows a rectangular tank that was filled up to 1/3 of its height with 7.2 litres of oil. Find the height of the tank and how many more litres of oil are needed to fill the tank to its brim. 1 litre = 1000 cm³.', '{"source":"mathMultiPart","display":"36 cm, 14.4 l","parts":[{"id":"a","accepted":["36 cm","36"],"points":1},{"id":"b","accepted":["14.4 l","14.4 litres","14.4 liters","14.4"],"points":1}]}', null, 2, 14),
  ('mo6-q15', 'math-olympiad-6', 'Part III', 'The average score of 3 tests that Jeffery took was 65 marks. He scored 85 marks for Mathematics. His English score was 12/17 of his Mathematics score. How many marks did Jeffery score for the last test?', '{"source":"mathMultiPart","display":"50","parts":[{"id":"answer","accepted":["50"],"points":2}]}', null, 2, 15)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  points = excluded.points,
  position = excluded.position;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, position)
values
  ('el1-q1', 'english-literacy-1', 'Part 1 - Rhyming Words', 'Boat', '{"source":"questionMap","accepted":["coat"],"display":"coat"}', null, 1),
  ('el1-q2', 'english-literacy-1', 'Part 1 - Rhyming Words', 'Glad', '{"source":"questionMap","accepted":["sad"],"display":"sad"}', null, 2),
  ('el1-q3', 'english-literacy-1', 'Part 1 - Rhyming Words', 'Cage', '{"source":"questionMap","accepted":["page"],"display":"page"}', null, 3),
  ('el1-q4', 'english-literacy-1', 'Part 1 - Rhyming Words', 'Wish', '{"source":"questionMap","accepted":["fish"],"display":"fish"}', null, 4),
  ('el1-q5', 'english-literacy-1', 'Part 1 - Rhyming Words', 'Play', '{"source":"questionMap","accepted":["bay"],"display":"bay"}', null, 5),
  ('el1-q6', 'english-literacy-1', 'Part 2 - Picture Naming', 'Name the picture for question 6.', '{"source":"questionMap","accepted":["truck"],"display":"truck"}', null, 6),
  ('el1-q7', 'english-literacy-1', 'Part 2 - Picture Naming', 'Name the picture for question 7.', '{"source":"questionMap","accepted":["crab"],"display":"crab"}', null, 7),
  ('el1-q8', 'english-literacy-1', 'Part 2 - Picture Naming', 'Name the picture for question 8.', '{"source":"questionMap","accepted":["flag"],"display":"flag"}', null, 8),
  ('el1-q9', 'english-literacy-1', 'Part 2 - Picture Naming', 'Name the picture for question 9.', '{"source":"questionMap","accepted":["glue"],"display":"glue"}', null, 9),
  ('el1-q10', 'english-literacy-1', 'Part 2 - Picture Naming', 'Name the picture for question 10.', '{"source":"questionMap","accepted":["oven"],"display":"oven"}', null, 10),
  ('el1-q11', 'english-literacy-1', 'Part 2 - Picture Naming', 'Name the picture for question 11.', '{"source":"questionMap","accepted":["clock"],"display":"clock"}', null, 11),
  ('el1-q12', 'english-literacy-1', 'Part 2 - Picture Naming', 'Name the picture for question 12.', '{"source":"questionMap","accepted":["crown"],"display":"crown"}', null, 12),
  ('el1-q13', 'english-literacy-1', 'Part 2 - Picture Naming', 'Name the picture for question 13.', '{"source":"questionMap","accepted":["broom"],"display":"broom"}', null, 13),
  ('el1-q14', 'english-literacy-1', 'Part 2 - Picture Naming', 'Name the picture for question 14.', '{"source":"questionMap","accepted":["frog"],"display":"frog"}', null, 14),
  ('el1-q15', 'english-literacy-1', 'Part 2 - Picture Naming', 'Name the picture for question 15.', '{"source":"questionMap","accepted":["spoon"],"display":"spoon"}', null, 15),
  ('el1-q16', 'english-literacy-1', 'Part 3 - Odd One Out', 'Choose the odd one out: star, cloud, car.', '{"source":"questionMap","accepted":["cloud"],"display":"cloud"}', null, 16),
  ('el1-q17', 'english-literacy-1', 'Part 3 - Odd One Out', 'Choose the odd one out: coin, toys, boy.', '{"source":"questionMap","accepted":["coin"],"display":"coin"}', null, 17),
  ('el1-q18', 'english-literacy-1', 'Part 3 - Odd One Out', 'Choose the odd one out: glass, grass, boat.', '{"source":"questionMap","accepted":["boat"],"display":"boat"}', null, 18),
  ('el1-q19', 'english-literacy-1', 'Part 3 - Odd One Out', 'Choose the odd one out: mouse, house, dog.', '{"source":"questionMap","accepted":["dog"],"display":"dog"}', null, 19),
  ('el1-q20', 'english-literacy-1', 'Part 3 - Odd One Out', 'Choose the odd one out: honey, bee, money.', '{"source":"questionMap","accepted":["bee"],"display":"bee"}', null, 20),
  ('el1-q21', 'english-literacy-1', 'Part 4 - Missing Letters', 'sup __ market', '{"source":"questionMap","accepted":["er"],"display":"er"}', null, 21),
  ('el1-q22', 'english-literacy-1', 'Part 4 - Missing Letters', '__ agonfly', '{"source":"questionMap","accepted":["dr"],"display":"dr"}', null, 22),
  ('el1-q23', 'english-literacy-1', 'Part 4 - Missing Letters', 'rainb __', '{"source":"questionMap","accepted":["ow"],"display":"ow"}', null, 23),
  ('el1-q24', 'english-literacy-1', 'Part 4 - Missing Letters', 'bestfr __ nd', '{"source":"questionMap","accepted":["ie"],"display":"ie"}', null, 24),
  ('el1-q25', 'english-literacy-1', 'Part 4 - Missing Letters', 'bedr __ m', '{"source":"questionMap","accepted":["oo"],"display":"oo"}', null, 25),
  ('el1-q26', 'english-literacy-1', 'Part 5 - Reading True or False', 'It is New Year''s Day.', '{"source":"questionMap","accepted":["false"],"display":"false"}', null, 26),
  ('el1-q27', 'english-literacy-1', 'Part 5 - Reading True or False', 'Marla and Tio are playing in the park.', '{"source":"questionMap","accepted":["false"],"display":"false"}', null, 27),
  ('el1-q28', 'english-literacy-1', 'Part 5 - Reading True or False', 'Their parents are watching TV.', '{"source":"questionMap","accepted":["true"],"display":"true"}', null, 28),
  ('el1-q29', 'english-literacy-1', 'Part 5 - Reading True or False', 'The children are planting flowers.', '{"source":"questionMap","accepted":["false"],"display":"false"}', null, 29),
  ('el1-q30', 'english-literacy-1', 'Part 5 - Reading True or False', 'Their teachers said trees provide home for birds.', '{"source":"questionMap","accepted":["true"],"display":"true"}', null, 30)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  position = excluded.position;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, position)
values
  ('el2-q1', 'english-literacy-2', 'Part 1 - Homophones', 'I (eight / ate) a lot for breakfast today.', '{"source":"questionMap","accepted":["ate"],"display":"ate"}', null, 1),
  ('el2-q2', 'english-literacy-2', 'Part 1 - Homophones', 'Mr. Smith is an (I / eye) doctor.', '{"source":"questionMap","accepted":["eye"],"display":"eye"}', null, 2),
  ('el2-q3', 'english-literacy-2', 'Part 1 - Homophones', 'Vic is spending his (week / weak) in the province.', '{"source":"questionMap","accepted":["week"],"display":"week"}', null, 3),
  ('el2-q4', 'english-literacy-2', 'Part 1 - Homophones', 'I can''t (wait / weight) to see you.', '{"source":"questionMap","accepted":["wait"],"display":"wait"}', null, 4),
  ('el2-q5', 'english-literacy-2', 'Part 1 - Homophones', 'My mom bought (too / two) shirts for me.', '{"source":"questionMap","accepted":["two"],"display":"two"}', null, 5),
  ('el2-q6', 'english-literacy-2', 'Part 2 - Plurals', 'Truck', '{"source":"questionMap","accepted":["trucks"],"display":"trucks"}', null, 6),
  ('el2-q7', 'english-literacy-2', 'Part 2 - Plurals', 'Box', '{"source":"questionMap","accepted":["boxes"],"display":"boxes"}', null, 7),
  ('el2-q8', 'english-literacy-2', 'Part 2 - Plurals', 'Tomato', '{"source":"questionMap","accepted":["tomatoes"],"display":"tomatoes"}', null, 8),
  ('el2-q9', 'english-literacy-2', 'Part 2 - Plurals', 'Key', '{"source":"questionMap","accepted":["keys"],"display":"keys"}', null, 9),
  ('el2-q10', 'english-literacy-2', 'Part 3 - Syllables', 'Effect', '{"source":"questionMap","accepted":["ef/fect","ef fect"],"display":"ef/fect"}', null, 10),
  ('el2-q11', 'english-literacy-2', 'Part 3 - Syllables', 'Faster', '{"source":"questionMap","accepted":["fast/er","fast er"],"display":"fast/er"}', null, 11),
  ('el2-q12', 'english-literacy-2', 'Part 3 - Syllables', 'Happens', '{"source":"questionMap","accepted":["hap/pens","hap pens"],"display":"hap/pens"}', null, 12),
  ('el2-q13', 'english-literacy-2', 'Part 3 - Syllables', 'Beautiful', '{"source":"questionMap","accepted":["beau/ti/ful","beau ti ful"],"display":"beau/ti/ful"}', null, 13),
  ('el2-q14', 'english-literacy-2', 'Part 3 - Syllables', 'Light', '{"source":"questionMap","accepted":["light"],"display":"light"}', null, 14),
  ('el2-q15', 'english-literacy-2', 'Part 3 - Syllables', 'Elephant', '{"source":"questionMap","accepted":["el/e/phant","el e phant"],"display":"el/e/phant"}', null, 15),
  ('el2-q16', 'english-literacy-2', 'Part 4 - Pronouns', 'The boys are over there. Can you see (they / them)?', '{"source":"questionMap","accepted":["them"],"display":"them"}', null, 16),
  ('el2-q17', 'english-literacy-2', 'Part 4 - Pronouns', 'Listen to (him / he)!', '{"source":"questionMap","accepted":["him"],"display":"him"}', null, 17),
  ('el2-q18', 'english-literacy-2', 'Part 4 - Pronouns', 'Look at (she / her). She''s very pretty.', '{"source":"questionMap","accepted":["her"],"display":"her"}', null, 18),
  ('el2-q19', 'english-literacy-2', 'Part 4 - Pronouns', 'Can you tell (we / us) your name?', '{"source":"questionMap","accepted":["us"],"display":"us"}', null, 19),
  ('el2-q20', 'english-literacy-2', 'Part 4 - Pronouns', 'Please help (I / me).', '{"source":"questionMap","accepted":["me"],"display":"me"}', null, 20),
  ('el2-q21', 'english-literacy-2', 'Part 5 - Reading Comprehension', 'What did the lady give to Rima?', '{"source":"aiSplitGrade","display":"The lady gave Rima saplings and seeds of flower plants."}', null, 21),
  ('el2-q22', 'english-literacy-2', 'Part 5 - Reading Comprehension', 'What did she do with the seeds?', '{"source":"aiSplitGrade","display":"Rima planted the saplings/seeds and sowed or watered them."}', null, 22),
  ('el2-q23', 'english-literacy-2', 'Part 5 - Reading Comprehension', 'How did Rima put up a small flower shop?', '{"source":"aiSplitGrade","display":"She saved or earned money from selling flowers."}', null, 23),
  ('el2-q24', 'english-literacy-2', 'Part 5 - Reading Comprehension', 'Why did she call it green gold?', '{"source":"aiSplitGrade","display":"The plants or flowers helped her earn money or improve her life."}', null, 24),
  ('el2-q25', 'english-literacy-2', 'Part 6 - Sentence Order', 'She saved enough money to open a small flower shop in the market.', '{"source":"questionMap","accepted":["5"],"display":"5"}', null, 25),
  ('el2-q26', 'english-literacy-2', 'Part 6 - Sentence Order', 'She thanked the lady who gave her the green gold.', '{"source":"questionMap","accepted":["6"],"display":"6"}', null, 26),
  ('el2-q27', 'english-literacy-2', 'Part 6 - Sentence Order', 'She watered the plants.', '{"source":"questionMap","accepted":["3"],"display":"3"}', null, 27),
  ('el2-q28', 'english-literacy-2', 'Part 6 - Sentence Order', 'Rima went to her small hut and dug the ground then she planted seeds.', '{"source":"questionMap","accepted":["2"],"display":"2"}', null, 28),
  ('el2-q29', 'english-literacy-2', 'Part 6 - Sentence Order', 'A lady gave her seeds and told her to plant it.', '{"source":"questionMap","accepted":["1"],"display":"1"}', null, 29),
  ('el2-q30', 'english-literacy-2', 'Part 6 - Sentence Order', 'Flowers bloomed and people bought flowers.', '{"source":"questionMap","accepted":["4"],"display":"4"}', null, 30)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  position = excluded.position;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, position)
values
  ('el3-q1', 'english-literacy-3', 'Part I - Synonyms', 'I like this song. It makes me at ease.', '{"source":"questionMap","accepted":["comfortable"],"display":"comfortable"}', null, 1),
  ('el3-q2', 'english-literacy-3', 'Part I - Synonyms', 'The ground is moist this morning.', '{"source":"questionMap","accepted":["wet"],"display":"wet"}', null, 2),
  ('el3-q3', 'english-literacy-3', 'Part I - Synonyms', 'The bullies at school irritate me.', '{"source":"questionMap","accepted":["annoy"],"display":"annoy"}', null, 3),
  ('el3-q4', 'english-literacy-3', 'Part I - Synonyms', 'The school is close to our house.', '{"source":"questionMap","accepted":["near"],"display":"near"}', null, 4),
  ('el3-q5', 'english-literacy-3', 'Part I - Synonyms', 'We can predict the weather.', '{"source":"questionMap","accepted":["forecast"],"display":"forecast"}', null, 5),
  ('el3-q6', 'english-literacy-3', 'Part II - Adjective or Adverb', 'Charlotte made a delicious salad.', '{"source":"questionMap","accepted":["adjective"],"display":"adjective"}', null, 6),
  ('el3-q7', 'english-literacy-3', 'Part II - Adjective or Adverb', 'Amy speaks softly.', '{"source":"questionMap","accepted":["adverb"],"display":"adverb"}', null, 7),
  ('el3-q8', 'english-literacy-3', 'Part II - Adjective or Adverb', 'The grumpy lady never smiles.', '{"source":"questionMap","accepted":["adjective"],"display":"adjective"}', null, 8),
  ('el3-q9', 'english-literacy-3', 'Part II - Adjective or Adverb', 'Jessie narrated a funny story.', '{"source":"questionMap","accepted":["adjective"],"display":"adjective"}', null, 9),
  ('el3-q10', 'english-literacy-3', 'Part II - Adjective or Adverb', 'Joe left the party happily.', '{"source":"questionMap","accepted":["adverb"],"display":"adverb"}', null, 10),
  ('el3-q11', 'english-literacy-3', 'Part III - Plurals', 'Mouse', '{"source":"questionMap","accepted":["mice"],"display":"mice"}', null, 11),
  ('el3-q12', 'english-literacy-3', 'Part III - Plurals', 'House', '{"source":"questionMap","accepted":["houses"],"display":"houses"}', null, 12),
  ('el3-q13', 'english-literacy-3', 'Part III - Plurals', 'Fairy', '{"source":"questionMap","accepted":["fairies"],"display":"fairies"}', null, 13),
  ('el3-q14', 'english-literacy-3', 'Part III - Plurals', 'Shelf', '{"source":"questionMap","accepted":["shelves"],"display":"shelves"}', null, 14),
  ('el3-q15', 'english-literacy-3', 'Part III - Plurals', 'Sheep', '{"source":"questionMap","accepted":["sheep"],"display":"sheep"}', null, 15),
  ('el3-q16', 'english-literacy-3', 'Part IV - Subjects', 'The boys are playing in the park.', '{"source":"questionMap","accepted":["the boys","boys"],"display":"the boys"}', null, 16),
  ('el3-q17', 'english-literacy-3', 'Part IV - Subjects', 'Ravi is drinking juice.', '{"source":"questionMap","accepted":["ravi"],"display":"Ravi"}', null, 17),
  ('el3-q18', 'english-literacy-3', 'Part IV - Subjects', 'The Eiffel Tower is amazing.', '{"source":"questionMap","accepted":["the eiffel tower","eiffel tower"],"display":"the Eiffel Tower"}', null, 18),
  ('el3-q19', 'english-literacy-3', 'Part IV - Subjects', 'He is a clever but lazy boy.', '{"source":"questionMap","accepted":["he"],"display":"he"}', null, 19),
  ('el3-q20', 'english-literacy-3', 'Part IV - Subjects', 'The parrot was sitting on the branch of the tree.', '{"source":"questionMap","accepted":["the parrot","parrot"],"display":"the parrot"}', null, 20),
  ('el3-q21', 'english-literacy-3', 'Part V - Reading True or False', 'Coca Cola was invented in June, 1886.', '{"source":"questionMap","accepted":["false"],"display":"false"}', null, 21),
  ('el3-q22', 'english-literacy-3', 'Part V - Reading True or False', 'Dr. John Pemberton is a pharmacist.', '{"source":"questionMap","accepted":["true"],"display":"true"}', null, 22),
  ('el3-q23', 'english-literacy-3', 'Part V - Reading True or False', 'Dr. Pemberton used a four-legged brass kettle to make the soft drink.', '{"source":"questionMap","accepted":["false"],"display":"false"}', null, 23),
  ('el3-q24', 'english-literacy-3', 'Part V - Reading True or False', 'Frank Robinson is a librarian.', '{"source":"questionMap","accepted":["false"],"display":"false"}', null, 24),
  ('el3-q25', 'english-literacy-3', 'Part V - Reading True or False', 'Mr. Robinson has bad penmanship.', '{"source":"questionMap","accepted":["false"],"display":"false"}', null, 25),
  ('el3-q26', 'english-literacy-3', 'Part V - Reading Comprehension', 'Who invented Coca Cola?', '{"source":"aiSplitGrade","display":"John Pemberton"}', null, 26),
  ('el3-q27', 'english-literacy-3', 'Part V - Reading Comprehension', 'Who made the famous logo of Coca Cola?', '{"source":"aiSplitGrade","display":"Frank Robinson"}', null, 27),
  ('el3-q28', 'english-literacy-3', 'Part V - Reading Comprehension', 'Where was Coca Cola first sold to the public?', '{"source":"aiSplitGrade","display":"at the soda fountain in Jacob''s Pharmacy in Atlanta"}', null, 28),
  ('el3-q29', 'english-literacy-3', 'Part V - Reading Comprehension', 'When was Coca Cola first sold to the public?', '{"source":"aiSplitGrade","display":"May 8, 1886"}', null, 29),
  ('el3-q30', 'english-literacy-3', 'Part V - Reading Comprehension', 'How much was the sales for the first year of Coca Cola?', '{"source":"aiSplitGrade","display":"about $50"}', null, 30)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  position = excluded.position;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, position)
values
  ('el4-q1', 'english-literacy-4', 'Part I - Homophones', 'When Sami pulled the bird''s (tail / tale), it flapped its wings.', '{"source":"questionMap","accepted":["tail"],"display":"tail"}', null, 1),
  ('el4-q2', 'english-literacy-4', 'Part I - Homophones', 'Please (right / write) down the following information.', '{"source":"questionMap","accepted":["write"],"display":"write"}', null, 2),
  ('el4-q3', 'english-literacy-4', 'Part I - Homophones', 'The (whole / hole) family will be attending the reunion.', '{"source":"questionMap","accepted":["whole"],"display":"whole"}', null, 3),
  ('el4-q4', 'english-literacy-4', 'Part I - Homophones', 'We must try our best to (caste / cast) away all our prejudices.', '{"source":"questionMap","accepted":["cast"],"display":"cast"}', null, 4),
  ('el4-q5', 'english-literacy-4', 'Part I - Homophones', 'The time is half (passed / past) ten.', '{"source":"questionMap","accepted":["past"],"display":"past"}', null, 5),
  ('el4-q6', 'english-literacy-4', 'Part II - Word Box', 'She can ___ the gift nicely.', '{"source":"questionMap","accepted":["wrap"],"display":"wrap"}', null, 6),
  ('el4-q7', 'english-literacy-4', 'Part II - Word Box', 'The little girl has a ___ attitude.', '{"source":"questionMap","accepted":["pleasant"],"display":"pleasant"}', null, 7),
  ('el4-q8', 'english-literacy-4', 'Part II - Word Box', 'He will give me a ___ on my birthday.', '{"source":"questionMap","accepted":["present"],"display":"present"}', null, 8),
  ('el4-q9', 'english-literacy-4', 'Part II - Word Box', 'I love to ___ butter on my bread.', '{"source":"questionMap","accepted":["spread"],"display":"spread"}', null, 9),
  ('el4-q10', 'english-literacy-4', 'Part II - Word Box', 'This perfume has a good ___.', '{"source":"questionMap","accepted":["scent"],"display":"scent"}', null, 10),
  ('el4-q11', 'english-literacy-4', 'Part III - Fact or Opinion', 'Spring is the most beautiful season of all.', '{"source":"questionMap","accepted":["opinion"],"display":"opinion"}', null, 11),
  ('el4-q12', 'english-literacy-4', 'Part III - Fact or Opinion', 'Your birthday comes only one day a year.', '{"source":"questionMap","accepted":["fact"],"display":"fact"}', null, 12),
  ('el4-q13', 'english-literacy-4', 'Part III - Fact or Opinion', 'April is a month with 30 days.', '{"source":"questionMap","accepted":["fact"],"display":"fact"}', null, 13),
  ('el4-q14', 'english-literacy-4', 'Part III - Fact or Opinion', 'Some families eat turkey on Thanksgiving.', '{"source":"questionMap","accepted":["fact"],"display":"fact"}', null, 14),
  ('el4-q15', 'english-literacy-4', 'Part III - Fact or Opinion', 'Everyone should make Valentine''s Day cards.', '{"source":"questionMap","accepted":["opinion"],"display":"opinion"}', null, 15),
  ('el4-q16', 'english-literacy-4', 'Part IV - Past Tense', 'We ___ the research together last time. (do)', '{"source":"questionMap","accepted":["did"],"display":"did"}', null, 16),
  ('el4-q17', 'english-literacy-4', 'Part IV - Past Tense', 'When he ___ from work, his wife ___. (come back / sleep)', '{"source":"questionMap","accepted":["came back / was sleeping","came back was sleeping"],"display":"came back / was sleeping"}', null, 17),
  ('el4-q18', 'english-literacy-4', 'Part IV - Past Tense', 'Andrew ___ his last weekend with his parents on the farm. (spend)', '{"source":"questionMap","accepted":["spent"],"display":"spent"}', null, 18),
  ('el4-q19', 'english-literacy-4', 'Part IV - Past Tense', 'Tom ___ the fence in the garden when his friend ___. (paint / drop by)', '{"source":"questionMap","accepted":["was painting / dropped by","was painting dropped by"],"display":"was painting / dropped by"}', null, 19),
  ('el4-q20', 'english-literacy-4', 'Part IV - Past Tense', 'My mother ___ a lot of sweets when she ___ in the supermarket. (buy / be)', '{"source":"questionMap","accepted":["bought / was","bought was"],"display":"bought / was"}', null, 20),
  ('el4-q21', 'english-literacy-4', 'Part V - Reading True or False', 'Dolphins are aquatic mammals.', '{"source":"questionMap","accepted":["true"],"display":"true"}', null, 21),
  ('el4-q22', 'english-literacy-4', 'Part V - Reading True or False', 'There are 30 different species of dolphins that have been recognized.', '{"source":"questionMap","accepted":["false"],"display":"false"}', null, 22),
  ('el4-q23', 'english-literacy-4', 'Part V - Reading True or False', 'Dolphins are intelligent and curious.', '{"source":"questionMap","accepted":["true"],"display":"true"}', null, 23),
  ('el4-q24', 'english-literacy-4', 'Part V - Reading True or False', 'Four species of dolphins live in the river.', '{"source":"questionMap","accepted":["true"],"display":"true"}', null, 24),
  ('el4-q25', 'english-literacy-4', 'Part V - Reading True or False', 'The skin of the dolphin is not sensitive to human touch.', '{"source":"questionMap","accepted":["false"],"display":"false"}', null, 25),
  ('el4-q26', 'english-literacy-4', 'Part V - Reading Comprehension', 'How many species of dolphins are marine dolphins?', '{"source":"aiSplitGrade","display":"32 species of dolphins are marine dolphins."}', null, 26),
  ('el4-q27', 'english-literacy-4', 'Part V - Reading Comprehension', 'What is the color of the dolphin''s body?', '{"source":"aiSplitGrade","display":"The dolphin''s body is grayish blue."}', null, 27),
  ('el4-q28', 'english-literacy-4', 'Part V - Reading Comprehension', 'How high can a dolphin leap in the air?', '{"source":"aiSplitGrade","display":"A dolphin can leap up to 30 feet in the air."}', null, 28),
  ('el4-q29', 'english-literacy-4', 'Part V - Reading Comprehension', 'What is the average life span for a dolphin in the wild?', '{"source":"aiSplitGrade","display":"The average lifespan is 17 years."}', null, 29),
  ('el4-q30', 'english-literacy-4', 'Part V - Reading Comprehension', 'Why are the dolphins at risk?', '{"source":"aiSplitGrade","display":"Dolphins are at risk because of habitat destruction, food problems, pollutants, fishing nets, boats, injuries, or death."}', null, 30)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  position = excluded.position;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, position)
values
  ('el5-q1', 'english-literacy-5', 'Part I - Correct Spelling', 'Choose the correctly spelled word: experiment, experement, iksperement, expirement.', '{"source":"questionMap","accepted":["experiment"],"display":"experiment"}', null, 1),
  ('el5-q2', 'english-literacy-5', 'Part I - Correct Spelling', 'Choose the correctly spelled word: sphaggetti, spaghetti, sphagheti, spagethie.', '{"source":"questionMap","accepted":["spaghetti"],"display":"spaghetti"}', null, 2),
  ('el5-q3', 'english-literacy-5', 'Part I - Correct Spelling', 'Choose the correctly spelled word: beleve, bileive, believe, belive.', '{"source":"questionMap","accepted":["believe"],"display":"believe"}', null, 3),
  ('el5-q4', 'english-literacy-5', 'Part I - Correct Spelling', 'Choose the correctly spelled word: business, buseness, businesse, bussiness.', '{"source":"questionMap","accepted":["business"],"display":"business"}', null, 4),
  ('el5-q5', 'english-literacy-5', 'Part I - Correct Spelling', 'Choose the correctly spelled word: article, artecle, arteckle, artickel.', '{"source":"questionMap","accepted":["article"],"display":"article"}', null, 5),
  ('el5-q6', 'english-literacy-5', 'Part II - Appropriate Word', 'My best friend is very (thoughtfully / thoughtful).', '{"source":"questionMap","accepted":["thoughtful"],"display":"thoughtful"}', null, 6),
  ('el5-q7', 'english-literacy-5', 'Part II - Appropriate Word', 'This problem is very (complication / complicated).', '{"source":"questionMap","accepted":["complicated"],"display":"complicated"}', null, 7),
  ('el5-q8', 'english-literacy-5', 'Part II - Appropriate Word', 'The reporter said the news (briefly / brief).', '{"source":"questionMap","accepted":["briefly"],"display":"briefly"}', null, 8),
  ('el5-q9', 'english-literacy-5', 'Part II - Appropriate Word', 'Julie is a (talentful / talented) girl.', '{"source":"questionMap","accepted":["talented"],"display":"talented"}', null, 9),
  ('el5-q10', 'english-literacy-5', 'Part II - Appropriate Word', 'Ballet dancers move (graceful / gracefully).', '{"source":"questionMap","accepted":["gracefully"],"display":"gracefully"}', null, 10),
  ('el5-q11', 'english-literacy-5', 'Part III - Active or Passive Voice', 'My wallet was lost in the bus station.', '{"source":"questionMap","accepted":["p","passive"],"display":"passive"}', null, 11),
  ('el5-q12', 'english-literacy-5', 'Part III - Active or Passive Voice', 'Sara writes a biography of a famous actress.', '{"source":"questionMap","accepted":["a","active"],"display":"active"}', null, 12),
  ('el5-q13', 'english-literacy-5', 'Part III - Active or Passive Voice', 'The mechanic fixed the broken engine.', '{"source":"questionMap","accepted":["a","active"],"display":"active"}', null, 13),
  ('el5-q14', 'english-literacy-5', 'Part III - Active or Passive Voice', 'This shop is owned by my father.', '{"source":"questionMap","accepted":["p","passive"],"display":"passive"}', null, 14),
  ('el5-q15', 'english-literacy-5', 'Part III - Active or Passive Voice', 'The baby spilled the milk on the floor.', '{"source":"questionMap","accepted":["a","active"],"display":"active"}', null, 15),
  ('el5-q16', 'english-literacy-5', 'Part IV - Odd One Out', 'Choose the word that does not belong: beauty, character, attitude, manner.', '{"source":"questionMap","accepted":["beauty"],"display":"beauty"}', null, 16),
  ('el5-q17', 'english-literacy-5', 'Part IV - Odd One Out', 'Choose the word that does not belong: produce, remove, create, invent.', '{"source":"questionMap","accepted":["remove"],"display":"remove"}', null, 17),
  ('el5-q18', 'english-literacy-5', 'Part IV - Odd One Out', 'Choose the word that does not belong: fresh, new, different, current.', '{"source":"questionMap","accepted":["different"],"display":"different"}', null, 18),
  ('el5-q19', 'english-literacy-5', 'Part IV - Odd One Out', 'Choose the word that does not belong: true, real, fake, genuine.', '{"source":"questionMap","accepted":["fake"],"display":"fake"}', null, 19),
  ('el5-q20', 'english-literacy-5', 'Part IV - Odd One Out', 'Choose the word that does not belong: strange, ordinary, normal, common.', '{"source":"questionMap","accepted":["strange"],"display":"strange"}', null, 20),
  ('el5-q21', 'english-literacy-5', 'Part V - Adjective Forms', 'Spending your free time reading is far ___ than spending it watching TV. (good)', '{"source":"questionMap","accepted":["better"],"display":"better"}', null, 21),
  ('el5-q22', 'english-literacy-5', 'Part V - Adjective Forms', 'February is the ___ month in Chicago. (cold)', '{"source":"questionMap","accepted":["coldest"],"display":"coldest"}', null, 22),
  ('el5-q23', 'english-literacy-5', 'Part V - Adjective Forms', 'My friend is ___ than yours. (fabulous)', '{"source":"questionMap","accepted":["more fabulous"],"display":"more fabulous"}', null, 23),
  ('el5-q24', 'english-literacy-5', 'Part V - Adjective Forms', 'Gulliver''s Travels is the ___ book that I''ve ever read. (interesting)', '{"source":"questionMap","accepted":["most interesting"],"display":"most interesting"}', null, 24),
  ('el5-q25', 'english-literacy-5', 'Part V - Adjective Forms', 'You are the ___ person I know. (kind)', '{"source":"questionMap","accepted":["kindest"],"display":"kindest"}', null, 25),
  ('el5-q26', 'english-literacy-5', 'Part VI - Reading Comprehension', 'Describe how an elephant seal''s movements are different on land than in the water.', '{"source":"aiSplitGrade","display":"On land, an elephant seal is clumsy and has difficulty moving; in water, it moves easily and gracefully."}', null, 26),
  ('el5-q27', 'english-literacy-5', 'Part VI - Reading Comprehension', 'Why do male elephant seals arrive on land before females during the breeding season?', '{"source":"aiSplitGrade","display":"Males arrive first to fight for dominance and decide which males will have large harems of females."}', null, 27),
  ('el5-q28', 'english-literacy-5', 'Part VI - Reading Comprehension', 'Describe two reasons why elephant seals come on land.', '{"source":"aiSplitGrade","display":"Elephant seals come on land to breed and give birth, and to molt."}', null, 28),
  ('el5-q29', 'english-literacy-5', 'Part VI - Reading Comprehension', 'How does an elephant seal obtain its food? What foods are part of its diet?', '{"source":"aiSplitGrade","display":"An elephant seal obtains food by diving to hunt. It eats squid, octopus, and fish."}', null, 29),
  ('el5-q30', 'english-literacy-5', 'Part VI - Reading Comprehension', 'Are elephant seals in danger of becoming extinct today? Why or why not?', '{"source":"aiSplitGrade","display":"Elephant seals are not in danger of becoming extinct today because laws protect their populations."}', null, 30)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  position = excluded.position;

insert into test_questions (id, test_id, part, prompt, answer_key, transcript_ref, position)
values
  ('sel1-q1', 'summer-english-level-1-pretest', 'Part I - Odd One Out', 'little, tiny, huge, small', '{"source":"questionMap","accepted":["huge"],"display":"huge","status":"draft_inferred"}', null, 1),
  ('sel1-q2', 'summer-english-level-1-pretest', 'Part I - Odd One Out', 'steady, fast, rapid, quick', '{"source":"questionMap","accepted":["steady"],"display":"steady","status":"draft_inferred"}', null, 2),
  ('sel1-q3', 'summer-english-level-1-pretest', 'Part I - Odd One Out', 'jolly, joyful, glad, unhappy', '{"source":"questionMap","accepted":["unhappy"],"display":"unhappy","status":"draft_inferred"}', null, 3),
  ('sel1-q4', 'summer-english-level-1-pretest', 'Part I - Odd One Out', 'freezing, snowy, warm, chilly', '{"source":"questionMap","accepted":["warm"],"display":"warm","status":"draft_inferred"}', null, 4),
  ('sel1-q5', 'summer-english-level-1-pretest', 'Part I - Odd One Out', 'noisy, quiet, deafening, loud', '{"source":"questionMap","accepted":["quiet"],"display":"quiet","status":"draft_inferred"}', null, 5),
  ('sel1-q6', 'summer-english-level-1-pretest', 'Part II - Alphabetical Order', 'numbers, teach, loud, grand', '{"source":"questionMap","accepted":["grand"],"display":"grand","status":"draft_inferred"}', null, 6),
  ('sel1-q7', 'summer-english-level-1-pretest', 'Part II - Alphabetical Order', 'seen, bright, sight, truth', '{"source":"questionMap","accepted":["bright"],"display":"bright","status":"draft_inferred"}', null, 7),
  ('sel1-q8', 'summer-english-level-1-pretest', 'Part II - Alphabetical Order', 'mot, light, stick, clap', '{"source":"questionMap","accepted":["clap"],"display":"clap","status":"draft_inferred"}', null, 8),
  ('sel1-q9', 'summer-english-level-1-pretest', 'Part II - Alphabetical Order', 'rule, rope, rake, ruler', '{"source":"questionMap","accepted":["rake"],"display":"rake","status":"draft_inferred"}', null, 9),
  ('sel1-q10', 'summer-english-level-1-pretest', 'Part II - Alphabetical Order', 'speak, spark, spam, spear', '{"source":"questionMap","accepted":["spam"],"display":"spam","status":"draft_inferred"}', null, 10),
  ('sel1-q11', 'summer-english-level-1-pretest', 'Part III - Sentence Order', 'Mike was invited to Lee''s birthday celebration.', '{"source":"questionMap","accepted":["1"],"display":"1","status":"draft_inferred"}', null, 11),
  ('sel1-q12', 'summer-english-level-1-pretest', 'Part III - Sentence Order', 'Lee''s dad took Mike home.', '{"source":"questionMap","accepted":["5"],"display":"5","status":"draft_inferred"}', null, 12),
  ('sel1-q13', 'summer-english-level-1-pretest', 'Part III - Sentence Order', 'Mike came to Lee''s house at 10.30 am.', '{"source":"questionMap","accepted":["2"],"display":"2","status":"draft_inferred"}', null, 13),
  ('sel1-q14', 'summer-english-level-1-pretest', 'Part III - Sentence Order', 'He ate a lot of cake and three hotdogs.', '{"source":"questionMap","accepted":["3"],"display":"3","status":"draft_inferred"}', null, 14),
  ('sel1-q15', 'summer-english-level-1-pretest', 'Part III - Sentence Order', 'After eating too much, he felt sick.', '{"source":"questionMap","accepted":["4"],"display":"4","status":"draft_inferred"}', null, 15),
  ('sel1-q16', 'summer-english-level-1-pretest', 'Part IV - Vocabulary Match', 'Fetch', '{"source":"questionMap","accepted":["to get something and bring it back"],"display":"b","status":"draft_inferred"}', null, 16),
  ('sel1-q17', 'summer-english-level-1-pretest', 'Part IV - Vocabulary Match', 'Mud', '{"source":"questionMap","accepted":["wet dirt"],"display":"d","status":"draft_inferred"}', null, 17),
  ('sel1-q18', 'summer-english-level-1-pretest', 'Part IV - Vocabulary Match', 'Puddle', '{"source":"questionMap","accepted":["a little pool of water"],"display":"a","status":"draft_inferred"}', null, 18),
  ('sel1-q19', 'summer-english-level-1-pretest', 'Part IV - Vocabulary Match', 'Drag', '{"source":"questionMap","accepted":["to pull"],"display":"e","status":"draft_inferred"}', null, 19),
  ('sel1-q20', 'summer-english-level-1-pretest', 'Part IV - Vocabulary Match', 'Rinse', '{"source":"questionMap","accepted":["to use water to get soap off"],"display":"c","status":"draft_inferred"}', null, 20),
  ('sel1-q21', 'summer-english-level-1-pretest', 'Part V - Homophones', 'My mother has a long ___.', '{"source":"questionMap","accepted":["hair"],"display":"hair","status":"draft_inferred"}', null, 21),
  ('sel1-q22', 'summer-english-level-1-pretest', 'Part V - Homophones', 'I can ___ my name in French.', '{"source":"questionMap","accepted":["write"],"display":"write","status":"draft_inferred"}', null, 22),
  ('sel1-q23', 'summer-english-level-1-pretest', 'Part V - Homophones', '___ do you live?', '{"source":"questionMap","accepted":["Where"],"display":"Where","status":"draft_inferred"}', null, 23),
  ('sel1-q24', 'summer-english-level-1-pretest', 'Part V - Homophones', 'I''ve got a ___, an apple and an orange.', '{"source":"questionMap","accepted":["pear"],"display":"pear","status":"draft_inferred"}', null, 24),
  ('sel1-q25', 'summer-english-level-1-pretest', 'Part V - Homophones', 'Sheila ate a ___ of cake.', '{"source":"questionMap","accepted":["piece"],"display":"piece","status":"draft_inferred"}', null, 25),
  ('sel1-q26', 'summer-english-level-1-pretest', 'Part VI - Reading Comprehension', 'How long was Tanya supposed to practice the piano?', '{"source":"questionMap","accepted":["1 hour"],"display":"c","status":"draft_inferred"}', null, 26),
  ('sel1-q27', 'summer-english-level-1-pretest', 'Part VI - Reading Comprehension', 'Instead of practicing, sometimes Tanya...', '{"source":"questionMap","accepted":["daydreamed"],"display":"c","status":"draft_inferred"}', null, 27),
  ('sel1-q28', 'summer-english-level-1-pretest', 'Part VI - Reading Comprehension', 'Who reminded Tanya she must practice until supper is ready?', '{"source":"questionMap","accepted":["Mom"],"display":"a","status":"draft_inferred"}', null, 28),
  ('sel1-q29', 'summer-english-level-1-pretest', 'Part VI - Reading Comprehension', 'Who took Tanya to the music store?', '{"source":"questionMap","accepted":["Grandma"],"display":"c","status":"draft_inferred"}', null, 29),
  ('sel1-q30', 'summer-english-level-1-pretest', 'Part VI - Reading Comprehension', 'Why does Tanya like the drums?', '{"source":"questionMap","accepted":["Drums are part of the marching band"],"display":"a","status":"draft_inferred"}', null, 30),
  ('sel2-q1', 'summer-english-level-2-pretest', 'Part I - Onomatopoeia', 'My brother likes to ___ his knuckles.', '{"source":"questionMap","accepted":["crack"],"display":"crack","status":"draft_inferred"}', null, 1),
  ('sel2-q2', 'summer-english-level-2-pretest', 'Part I - Onomatopoeia', 'The kitten ___ softly as it rubbed against my legs.', '{"source":"questionMap","accepted":["purred"],"display":"purred","status":"draft_inferred"}', null, 2),
  ('sel2-q3', 'summer-english-level-2-pretest', 'Part I - Onomatopoeia', 'The moth ___ in through the open window.', '{"source":"questionMap","accepted":["fluttered"],"display":"fluttered","status":"draft_inferred"}', null, 3),
  ('sel2-q4', 'summer-english-level-2-pretest', 'Part I - Onomatopoeia', 'The speeding car ___ right past us.', '{"source":"questionMap","accepted":["zoomed"],"display":"zoomed","status":"draft_inferred"}', null, 4),
  ('sel2-q5', 'summer-english-level-2-pretest', 'Part I - Onomatopoeia', 'The milkshake was too thick to ___ through a straw, so I asked for a spoon.', '{"source":"questionMap","accepted":["slurp"],"display":"slurp","status":"draft_inferred"}', null, 5),
  ('sel2-q6', 'summer-english-level-2-pretest', 'Part II - Vocabulary Match', 'Errand', '{"source":"questionMap","accepted":["a trip to deliver a message or to do a particular thing"],"display":"c","status":"draft_inferred"}', null, 6),
  ('sel2-q7', 'summer-english-level-2-pretest', 'Part II - Vocabulary Match', 'Gruff', '{"source":"questionMap","accepted":["rough or rude"],"display":"a","status":"draft_inferred"}', null, 7),
  ('sel2-q8', 'summer-english-level-2-pretest', 'Part II - Vocabulary Match', 'Burly', '{"source":"questionMap","accepted":["strong"],"display":"e","status":"draft_inferred"}', null, 8),
  ('sel2-q9', 'summer-english-level-2-pretest', 'Part II - Vocabulary Match', 'Array', '{"source":"questionMap","accepted":["an impressive display"],"display":"b","status":"draft_inferred"}', null, 9),
  ('sel2-q10', 'summer-english-level-2-pretest', 'Part II - Vocabulary Match', 'Wharf', '{"source":"questionMap","accepted":["a dock"],"display":"d","status":"draft_inferred"}', null, 10),
  ('sel2-q11', 'summer-english-level-2-pretest', 'Part III - Past Tense', 'Last week I ___ (go) horseback riding.', '{"source":"questionMap","accepted":["went"],"display":"went","status":"draft_inferred"}', null, 11),
  ('sel2-q12', 'summer-english-level-2-pretest', 'Part III - Past Tense', 'We ___ (lose) the championship game.', '{"source":"questionMap","accepted":["lost"],"display":"lost","status":"draft_inferred"}', null, 12),
  ('sel2-q13', 'summer-english-level-2-pretest', 'Part III - Past Tense', 'Josh ___ (tear) his knee ligaments during practice.', '{"source":"questionMap","accepted":["tore"],"display":"tore","status":"draft_inferred"}', null, 13),
  ('sel2-q14', 'summer-english-level-2-pretest', 'Part III - Past Tense', 'The boys ___ (eat) their supper without complaint.', '{"source":"questionMap","accepted":["ate"],"display":"ate","status":"draft_inferred"}', null, 14),
  ('sel2-q15', 'summer-english-level-2-pretest', 'Part III - Past Tense', 'Beverly was ___ (sting) by the wasp.', '{"source":"questionMap","accepted":["stung"],"display":"stung","status":"draft_inferred"}', null, 15),
  ('sel2-q16', 'summer-english-level-2-pretest', 'Part IV - Pronoun Rewrite', 'Grandma''s pictures tell stories about Grandma''s life.', '{"source":"aiSplitGrade","display":"They tell stories about her life.","status":"draft_inferred"}', null, 16),
  ('sel2-q17', 'summer-english-level-2-pretest', 'Part IV - Pronoun Rewrite', 'Sarah gave a picture to Wally and Mike.', '{"source":"aiSplitGrade","display":"She gave a picture to them.","status":"draft_inferred"}', null, 17),
  ('sel2-q18', 'summer-english-level-2-pretest', 'Part IV - Pronoun Rewrite', 'Harry and I played boardgames with Mark.', '{"source":"aiSplitGrade","display":"We played boardgames with him.","status":"draft_inferred"}', null, 18),
  ('sel2-q19', 'summer-english-level-2-pretest', 'Part IV - Pronoun Rewrite', 'The chopping board is on the table.', '{"source":"aiSplitGrade","display":"It is on the table.","status":"draft_inferred"}', null, 19),
  ('sel2-q20', 'summer-english-level-2-pretest', 'Part IV - Pronoun Rewrite', 'Thea and Ann are looking for the English book.', '{"source":"aiSplitGrade","display":"They are looking for the English book.","status":"draft_inferred"}', null, 20),
  ('sel2-q21', 'summer-english-level-2-pretest', 'Part V - Fact or Opinion', 'Trees produce oxygen.', '{"source":"questionMap","accepted":["F"],"display":"F","status":"draft_inferred"}', null, 21),
  ('sel2-q22', 'summer-english-level-2-pretest', 'Part V - Fact or Opinion', 'Football is a fun sport.', '{"source":"questionMap","accepted":["O"],"display":"O","status":"draft_inferred"}', null, 22),
  ('sel2-q23', 'summer-english-level-2-pretest', 'Part V - Fact or Opinion', 'Ice hockey is played with sticks and a puck.', '{"source":"questionMap","accepted":["F"],"display":"F","status":"draft_inferred"}', null, 23),
  ('sel2-q24', 'summer-english-level-2-pretest', 'Part V - Fact or Opinion', 'Thailand''s capital is Bangkok.', '{"source":"questionMap","accepted":["F"],"display":"F","status":"draft_inferred"}', null, 24),
  ('sel2-q25', 'summer-english-level-2-pretest', 'Part V - Fact or Opinion', 'Dogs are the best pet animals in the world.', '{"source":"questionMap","accepted":["O"],"display":"O","status":"draft_inferred"}', null, 25),
  ('sel2-q26', 'summer-english-level-2-pretest', 'Part VI - Reading Comprehension', 'What do drops of water turn into?', '{"source":"aiSplitGrade","display":"water vapor","status":"draft_inferred"}', null, 26),
  ('sel2-q27', 'summer-english-level-2-pretest', 'Part VI - Reading Comprehension', 'What are two ways clouds get their names?', '{"source":"aiSplitGrade","display":"Clouds get their names by where they are found in the sky and by their shape.","status":"draft_inferred"}', null, 27),
  ('sel2-q28', 'summer-english-level-2-pretest', 'Part VI - Reading Comprehension', 'What kind of clouds are high clouds?', '{"source":"aiSplitGrade","display":"Cirrus clouds are high clouds.","status":"draft_inferred"}', null, 28),
  ('sel2-q29', 'summer-english-level-2-pretest', 'Part VI - Reading Comprehension', 'What clouds look like giant cotton balls?', '{"source":"aiSplitGrade","display":"Cumulus clouds look like giant cotton balls.","status":"draft_inferred"}', null, 29),
  ('sel2-q30', 'summer-english-level-2-pretest', 'Part VI - Reading Comprehension', 'What causes droplets of water to fall to Earth?', '{"source":"aiSplitGrade","display":"Gravity causes droplets of water to fall to Earth.","status":"draft_inferred"}', null, 30),
  ('sel3-q1', 'summer-english-level-3-pretest', 'Part I - Prefixes and Suffixes', 'I can''t answer this question. It is ___ (possible).', '{"source":"questionMap","accepted":["impossible"],"display":"impossible","status":"draft_inferred"}', null, 1),
  ('sel3-q2', 'summer-english-level-3-pretest', 'Part I - Prefixes and Suffixes', 'Our science ___ is very young. (teach)', '{"source":"questionMap","accepted":["teacher"],"display":"teacher","status":"draft_inferred"}', null, 2),
  ('sel3-q3', 'summer-english-level-3-pretest', 'Part I - Prefixes and Suffixes', 'Paul never waits in the queues. He is too ___ (patient).', '{"source":"questionMap","accepted":["impatient"],"display":"impatient","status":"draft_inferred"}', null, 3),
  ('sel3-q4', 'summer-english-level-3-pretest', 'Part I - Prefixes and Suffixes', 'That was a great film. It was really ___ (enjoy).', '{"source":"questionMap","accepted":["enjoyable"],"display":"enjoyable","status":"draft_inferred"}', null, 4),
  ('sel3-q5', 'summer-english-level-3-pretest', 'Part I - Prefixes and Suffixes', 'If you have a haircut, it will change your ___ (appear).', '{"source":"questionMap","accepted":["appearance"],"display":"appearance","status":"draft_inferred"}', null, 5),
  ('sel3-q6', 'summer-english-level-3-pretest', 'Part I - Prefixes and Suffixes', 'When you ___ this paragraph, make it shorter. (write)', '{"source":"questionMap","accepted":["rewrite"],"display":"rewrite","status":"draft_inferred"}', null, 6),
  ('sel3-q7', 'summer-english-level-3-pretest', 'Part I - Prefixes and Suffixes', 'I like this town. The people are very ___ (friend).', '{"source":"questionMap","accepted":["friendly"],"display":"friendly","status":"draft_inferred"}', null, 7),
  ('sel3-q8', 'summer-english-level-3-pretest', 'Part I - Prefixes and Suffixes', 'Kate started crying because she was so ___ (happy).', '{"source":"questionMap","accepted":["unhappy"],"display":"unhappy","status":"draft_inferred"}', null, 8),
  ('sel3-q9', 'summer-english-level-3-pretest', 'Part II - Word Meaning', 'The word suffice means...', '{"source":"questionMap","accepted":["enough"],"display":"a","status":"draft_inferred"}', null, 9),
  ('sel3-q10', 'summer-english-level-3-pretest', 'Part II - Word Meaning', 'Something that is collapsible is...', '{"source":"questionMap","accepted":["able to be broken down or folded up"],"display":"c","status":"draft_inferred"}', null, 10),
  ('sel3-q11', 'summer-english-level-3-pretest', 'Part II - Word Meaning', 'What do you do if you make ends meet?', '{"source":"questionMap","accepted":["have just enough money to get by"],"display":"d","status":"draft_inferred"}', null, 11),
  ('sel3-q12', 'summer-english-level-3-pretest', 'Part II - Word Meaning', 'A place that is dank is...', '{"source":"questionMap","accepted":["damp and chilly"],"display":"d","status":"draft_inferred"}', null, 12),
  ('sel3-q13', 'summer-english-level-3-pretest', 'Part II - Word Meaning', 'The word vigor means...', '{"source":"questionMap","accepted":["energy and strength"],"display":"c","status":"draft_inferred"}', null, 13),
  ('sel3-q14', 'summer-english-level-3-pretest', 'Part II - Word Meaning', 'If you are summoned to the office, that means you are...', '{"source":"questionMap","accepted":["called to appear"],"display":"c","status":"draft_inferred"}', null, 14),
  ('sel3-q15', 'summer-english-level-3-pretest', 'Part II - Word Meaning', 'The word gratitude means...', '{"source":"questionMap","accepted":["appreciation"],"display":"d","status":"draft_inferred"}', null, 15),
  ('sel3-q16', 'summer-english-level-3-pretest', 'Part III - Fact or Opinion', 'The United States is the greatest country in the world.', '{"source":"questionMap","accepted":["O"],"display":"O","status":"draft_inferred"}', null, 16),
  ('sel3-q17', 'summer-english-level-3-pretest', 'Part III - Fact or Opinion', 'The Mariana Trench is the deepest place in the ocean.', '{"source":"questionMap","accepted":["F"],"display":"F","status":"draft_inferred"}', null, 17),
  ('sel3-q18', 'summer-english-level-3-pretest', 'Part III - Fact or Opinion', 'Carnivores are meat eaters.', '{"source":"questionMap","accepted":["F"],"display":"F","status":"draft_inferred"}', null, 18),
  ('sel3-q19', 'summer-english-level-3-pretest', 'Part III - Fact or Opinion', 'All dinosaurs are extinct.', '{"source":"questionMap","accepted":["F"],"display":"F","status":"draft_inferred"}', null, 19),
  ('sel3-q20', 'summer-english-level-3-pretest', 'Part III - Fact or Opinion', 'Basketball is more interesting than football.', '{"source":"questionMap","accepted":["O"],"display":"O","status":"draft_inferred"}', null, 20),
  ('sel3-q21', 'summer-english-level-3-pretest', 'Part IV - Verb Agreement', 'All of the dogs in the neighborhood ___ barking.', '{"source":"questionMap","accepted":["were"],"display":"were","status":"draft_inferred"}', null, 21),
  ('sel3-q22', 'summer-english-level-3-pretest', 'Part IV - Verb Agreement', 'My friends and my mother ___ each other.', '{"source":"questionMap","accepted":["like"],"display":"like","status":"draft_inferred"}', null, 22),
  ('sel3-q23', 'summer-english-level-3-pretest', 'Part IV - Verb Agreement', 'Fifty dollars ___ a lot to pay for a dinner.', '{"source":"questionMap","accepted":["is"],"display":"is","status":"draft_inferred"}', null, 23),
  ('sel3-q24', 'summer-english-level-3-pretest', 'Part IV - Verb Agreement', 'Six people ___ in a small house.', '{"source":"questionMap","accepted":["live"],"display":"live","status":"draft_inferred"}', null, 24),
  ('sel3-q25', 'summer-english-level-3-pretest', 'Part IV - Verb Agreement', 'Mathematics ___ a very difficult subject.', '{"source":"questionMap","accepted":["is"],"display":"is","status":"draft_inferred"}', null, 25),
  ('sel3-q26', 'summer-english-level-3-pretest', 'Part V - Reading Comprehension', 'What is the goal of Tetris?', '{"source":"questionMap","accepted":["To make complete lines"],"display":"c","status":"draft_inferred"}', null, 26),
  ('sel3-q27', 'summer-english-level-3-pretest', 'Part V - Reading Comprehension', 'After which is Tetris named?', '{"source":"questionMap","accepted":["Tennis"],"display":"d","status":"draft_inferred"}', null, 27),
  ('sel3-q28', 'summer-english-level-3-pretest', 'Part V - Reading Comprehension', 'Which event happened first?', '{"source":"questionMap","accepted":["Tetris was played with letters instead of blocks"],"display":"a","status":"draft_inferred"}', null, 28),
  ('sel3-q29', 'summer-english-level-3-pretest', 'Part V - Reading Comprehension', 'What is the main idea of the second paragraph?', '{"source":"questionMap","accepted":["To explain how Tetris is played"],"display":"b","status":"draft_inferred"}', null, 29),
  ('sel3-q30', 'summer-english-level-3-pretest', 'Part V - Reading Comprehension', 'According to Dr. Richard Haier, which is true about Tetris?', '{"source":"questionMap","accepted":["Tetris boosts mental activity"],"display":"c","status":"draft_inferred"}', null, 30)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  position = excluded.position;

insert into public.test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
  ('cie-igcse-cs-p3-q1a', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(a) Complete Table 1.1 for the labelled animal and plant cells.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q1a","points":4,"display":"A: cell membrane; D: site of aerobic respiration; G: support (storage accepted)","status":"official","parts":[{"id":"aName","accepted":["cell membrane","cell surface membrane"],"points":1,"normalizer":"text"},{"id":"dFunction","accepted":[],"keywords":[["aerobic","respiration"],["site","respiration"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"vacuoleLetter","accepted":["G"],"points":1,"normalizer":"text"},{"id":"vacuoleFunction","accepted":[],"keywords":[["support"],["storage"],["stores","cell sap"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 4, 1),
  ('cie-igcse-cs-p3-q1b', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(b) Complete the order of increasing size between cell and organism using organ, organ system and tissue.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q1b","points":2,"display":"cell → tissue → organ → organ system → organism","status":"official","parts":[{"id":"first","accepted":["tissue"],"points":1,"normalizer":"text"},{"id":"second","accepted":["organ"],"points":1,"normalizer":"text"},{"id":"third","accepted":["organ system"],"points":1,"normalizer":"text"}],"scoreThresholds":[{"minCorrect":2,"points":1},{"minCorrect":3,"points":2}]}'::jsonb, null, 2, 2),
  ('cie-igcse-cs-p3-q1ci', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(c)(i) State the name of an upper chamber of the heart.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q1ci","points":1,"display":"atrium / atria","status":"official","parts":[{"id":"answer","accepted":["atrium","atria"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 3),
  ('cie-igcse-cs-p3-q1cii', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(c)(ii) State the type of blood vessel that transports blood to the heart.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q1cii","points":1,"display":"vein","status":"official","parts":[{"id":"answer","accepted":["vein","veins"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 4),
  ('cie-igcse-cs-p3-q1ciii', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(c)(iii) State the function of red blood cells.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q1ciii","points":1,"display":"transport oxygen","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["transport","oxygen"],["carry","oxygen"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 5),
  ('cie-igcse-cs-p3-q1d', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(d) State one other way, apart from white blood cells, that the human body defends itself against pathogens.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q1d","points":1,"display":"skin / hairs in the nose / mucus / stomach acid","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["skin"],["hair","nose"],["mucus"],["stomach","acid"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 6),
  ('cie-igcse-cs-p3-q2ai', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(a)(i) Complete the sentences to explain the iodine-test results. Only plant X contains ___, showing that photosynthesis requires ___.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q2ai","points":2,"display":"starch; carbon dioxide","status":"official","parts":[{"id":"substance","accepted":["starch"],"points":1,"normalizer":"text"},{"id":"requirement","accepted":["carbon dioxide","co2"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 7),
  ('cie-igcse-cs-p3-q2aii', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(a)(ii) State the name of the green pigment needed for photosynthesis.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q2aii","points":1,"display":"chlorophyll","status":"official","parts":[{"id":"answer","accepted":["chlorophyll"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 8),
  ('cie-igcse-cs-p3-q2bi', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(b)(i) Identify the temperature at which the rate of photosynthesis for plant Q is highest.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q2bi","points":1,"display":"28–30 °C","status":"official","parts":[{"id":"answer","accepted":["28","29","30","28 c","29 c","30 c","28 °c","29 °c","30 °c"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 9),
  ('cie-igcse-cs-p3-q2bii', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(b)(ii) Desert temperatures are often higher than 40 °C. Explain why plant S would not survive in a desert. Use the word enzyme.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q2bii","points":2,"display":"Its enzyme stops working above its optimum, so photosynthesis and glucose production stop.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["enzyme","lower","temperature"],["enzyme","stop"],["enzyme","denature"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":[],"keywords":[["no","photosynthesis"],["no","glucose"],["no","sugar"],["no","carbohydrate"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 10),
  ('cie-igcse-cs-p3-q2ci', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(c)(i) Identify part X on the carpel.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q2ci","points":1,"display":"stigma","status":"official","parts":[{"id":"answer","accepted":["stigma"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 11),
  ('cie-igcse-cs-p3-q2cii', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(c)(ii) Describe fertilisation in an ovule.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q2cii","points":1,"display":"A pollen nucleus fuses with a nucleus in the ovule.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["pollen","nucleus","fuses","nucleus","ovule"],["male","nucleus","fuses","female","nucleus"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 12),
  ('cie-igcse-cs-p3-q3ai', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(a)(i) Identify the producer in the food web.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q3ai","points":1,"display":"phytoplankton","status":"official","parts":[{"id":"answer","accepted":["phytoplankton"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 13),
  ('cie-igcse-cs-p3-q3aii', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(a)(ii) Select each term that describes the puffin in the food web.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q3aii","points":2,"display":"carnivore; tertiary consumer","status":"official","parts":[{"id":"selected","accepted":["carnivore"],"points":1,"normalizer":"contains"},{"id":"selected","accepted":["tertiary consumer"],"points":1,"normalizer":"contains"}]}'::jsonb, null, 2, 14),
  ('cie-igcse-cs-p3-q3aiii', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(a)(iii) Pollution can kill squid. Explain how this may reduce the number of foxes.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q3aiii","points":2,"display":"Puffins have less squid to eat, then foxes have fewer puffins to eat.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["less","squid","puffin"],["fewer","squid","puffin"],["puffin","less","food"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":[],"keywords":[["less","puffin","fox"],["fewer","puffin","fox"],["fox","less","food"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 15),
  ('cie-igcse-cs-p3-q3aiv', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(a)(iv) State two reasons, other than pollution, why squid may become endangered.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q3aiv","points":2,"display":"Any two approved causes, such as climate change and overharvesting.","status":"official","parts":[{"id":"reason1","accepted":[],"keywords":[["climate","change"],["habitat","destruction"],["hunting"],["overharvesting"],["introduced","species"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"reason2","accepted":[],"keywords":[["climate","change"],["habitat","destruction"],["hunting"],["overharvesting"],["introduced","species"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 16),
  ('cie-igcse-cs-p3-q3b', 'cie-igcse-combined-science-paper-3-core', 'Biology 1–3', '(b) Complete the definition: A decomposer gets its ___ from dead or waste ___ material.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q3b","points":2,"display":"energy; organic","status":"official","parts":[{"id":"first","accepted":["energy"],"points":1,"normalizer":"text"},{"id":"second","accepted":["organic"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 17),
  ('cie-igcse-cs-p3-q4a', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(a) State the name of the positive electrode in the electrolysis apparatus.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q4a","points":1,"display":"anode","status":"official","parts":[{"id":"answer","accepted":["anode"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 18),
  ('cie-igcse-cs-p3-q4b', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(b) Identify the gases produced at the positive and negative electrodes.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q4b","points":2,"display":"positive: chlorine; negative: hydrogen","status":"official","parts":[{"id":"positive","accepted":["chlorine","cl2"],"points":1,"normalizer":"text"},{"id":"negative","accepted":["hydrogen","h2"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 19),
  ('cie-igcse-cs-p3-q4ci', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(c)(i) State what is meant by an alkali.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q4ci","points":1,"display":"a soluble base","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["soluble","base"],["soluble","metal","oxide"],["soluble","metal","hydroxide"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 20),
  ('cie-igcse-cs-p3-q4cii', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(c)(ii) Methyl orange changes from orange to which colour in an alkali?', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q4cii","points":1,"display":"yellow","status":"official","parts":[{"id":"answer","accepted":["yellow"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 21),
  ('cie-igcse-cs-p3-q4di', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(d)(i) Complete the word equation: sodium hydroxide + sulfuric acid → ___ + ___.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q4di","points":1,"display":"sodium sulfate + water","status":"official","parts":[{"id":"product1","accepted":["sodium sulfate"],"points":0.5,"normalizer":"text"},{"id":"product2","accepted":["water"],"points":0.5,"normalizer":"text"}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb, null, 1, 22),
  ('cie-igcse-cs-p3-q4dii', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(d)(ii) State what is meant by an exothermic reaction.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q4dii","points":2,"display":"Thermal energy is transferred to the surroundings, increasing their temperature.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["thermal","energy","surroundings"],["heat","surroundings"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":[],"keywords":[["surroundings","temperature","increase"],["surroundings","warmer"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 23),
  ('cie-igcse-cs-p3-q5a', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(a) State one use of refinery gas and one use of gasoline.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q5a","points":2,"display":"refinery gas: heating/cooking; gasoline: fuel for cars, vans or lorries","status":"official","parts":[{"id":"refineryGas","accepted":[],"keywords":[["heating"],["cooking"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"gasoline","accepted":[],"keywords":[["car"],["van"],["lorry"],["vehicle"],["fuel"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 24),
  ('cie-igcse-cs-p3-q5bi', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(b)(i) State the molecular formula of hydrocarbon A.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q5bi","points":1,"display":"C3H8","status":"official","parts":[{"id":"answer","accepted":["c3h8","C3H8"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 25),
  ('cie-igcse-cs-p3-q5bii', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(b)(ii) State which hydrocarbon is saturated and give a reason.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q5bii","points":1,"display":"A, because all carbon–carbon bonds are single.","status":"official","parts":[{"id":"hydrocarbon","accepted":["A"],"points":0.5,"normalizer":"text"},{"id":"reason","accepted":[],"keywords":[["all","carbon","carbon","single"],["all","c c","single"]],"points":0.5,"normalizer":"keywords","reviewRecommended":true}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb, null, 1, 26),
  ('cie-igcse-cs-p3-q5biii', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(b)(iii) State the chemical test used to distinguish A and B, and the observation for each.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q5biii","points":2,"display":"Aqueous bromine remains orange with A and is decolourised by B.","status":"official","parts":[{"id":"test","accepted":[],"keywords":[["aqueous","bromine"],["bromine","water"],["br2"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"aObservation","accepted":[],"keywords":[["stays","orange"],["remains","orange"]],"points":0.5,"normalizer":"keywords","reviewRecommended":true},{"id":"bObservation","accepted":[],"keywords":[["decolour"],["colorless"],["colourless"]],"points":0.5,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 27),
  ('cie-igcse-cs-p3-q5c', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(c) Complete the balanced equation, including missing state symbols: CH4(g) + ___ O2(___) → CO2(___) + ___ H2O(l).', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q5c","points":2,"display":"CH4(g) + 2O2(g) → CO2(g) + 2H2O(l)","status":"official","parts":[{"id":"coefficients","accepted":["2, 2","2 2","2,2"],"points":1,"normalizer":"text"},{"id":"states","accepted":["g, g","g g","g,g"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 28),
  ('cie-igcse-cs-p3-q5d', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(d) State one physical property of methane.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q5d","points":1,"display":"low melting point / low boiling point / low electrical conductivity","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["low","melting","point"],["low","boiling","point"],["low","electrical","conductivity"],["poor","electrical","conductor"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 29),
  ('cie-igcse-cs-p3-q6a', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(a) For an iron atom shown as ⁵⁶₂₆Fe, deduce the number of electrons and neutrons.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q6a","points":2,"display":"26 electrons; 30 neutrons","status":"official","parts":[{"id":"electrons","accepted":["26"],"points":1,"normalizer":"text"},{"id":"neutrons","accepted":["30"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 30),
  ('cie-igcse-cs-p3-q6bi', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(b)(i) Describe how Fe²⁺ ions are formed from iron atoms.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q6bi","points":1,"display":"An iron atom loses two electrons.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["loses","two","electron"],["lose","2","electron"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 31),
  ('cie-igcse-cs-p3-q6bii', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(b)(ii) Describe what is observed when aqueous sodium hydroxide is added to aqueous iron(II) ions.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q6bii","points":2,"display":"A green precipitate forms.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["green"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":[],"keywords":[["precipitate"],["ppt"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 32),
  ('cie-igcse-cs-p3-q6ci', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(c)(i) Explain why iron reacting with dilute hydrochloric acid is a chemical change.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q6ci","points":1,"display":"A new substance is made.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["new","substance"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 33),
  ('cie-igcse-cs-p3-q6cii', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(c)(ii) State the test for hydrogen and the positive result.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q6cii","points":1,"display":"A lighted splint gives a squeaky pop.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["lighted","splint","squeaky","pop"],["burning","splint","pop"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 34),
  ('cie-igcse-cs-p3-q6d', 'cie-igcse-combined-science-paper-3-core', 'Chemistry 4–6', '(d) Describe what is meant by a catalyst.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q6d","points":2,"display":"A catalyst increases reaction rate and is unchanged at the end.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["increase","rate"],["speeds","reaction"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":[],"keywords":[["unchanged","end"],["not","used","up"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 35),
  ('cie-igcse-cs-p3-q7ai', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(a)(i) State the name of component X in the heater circuit.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q7ai","points":1,"display":"electric motor","status":"official","parts":[{"id":"answer","accepted":["electric motor","motor"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 36),
  ('cie-igcse-cs-p3-q7aii', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(a)(ii) The current in component X is 0.5 A and the current in the heater is 8.3 A. Select the current from the source.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q7aii","points":1,"display":"8.8 A","status":"official","parts":[{"id":"answer","accepted":["8.8 A"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 37),
  ('cie-igcse-cs-p3-q7aiii', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(a)(iii) A 2.0 kW heater runs for 5.5 hours at $0.15 per kWh. Calculate the cost.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q7aiii","points":2,"display":"$1.65 ($1.70 accepted)","status":"official","parts":[{"id":"working","accepted":[],"keywords":[["0.15","2.0","5.5"],["cost","power","time"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":["1.65","1.70","$1.65","$1.70"],"points":2,"normalizer":"text"}]}'::jsonb, null, 2, 38),
  ('cie-igcse-cs-p3-q7b', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(b) A wind turbine produces 2200 W. Calculate the energy transferred in 15 seconds.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q7b","points":2,"display":"33 000 J","status":"official","parts":[{"id":"working","accepted":[],"keywords":[["2200","15"],["energy","power","time"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":["33000","33 000","33000 j"],"points":2,"normalizer":"text"}]}'::jsonb, null, 2, 39),
  ('cie-igcse-cs-p3-q7ci', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(c)(i) State the colour of visible light with the longest wavelength.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q7ci","points":1,"display":"red","status":"official","parts":[{"id":"answer","accepted":["red"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 40),
  ('cie-igcse-cs-p3-q7cii', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(c)(ii) State one other region, apart from visible light, in which most solar energy is radiated.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q7cii","points":1,"display":"infrared or ultraviolet","status":"official","parts":[{"id":"answer","accepted":["infrared","infra-red","ultraviolet","ultra-violet","uv","ir"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 41),
  ('cie-igcse-cs-p3-q8ai', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(a)(i) A spacecraft has a mass of 3.1 × 10³ kg. Calculate its weight on Earth. Include the unit.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q8ai","points":3,"display":"30 000 N (30.38 kN or 30.4 kN accepted)","status":"official","parts":[{"id":"working","accepted":[],"keywords":[["weight","mass","gravitational"],["w","m","g"],["3.1","10","9.8"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":["30000 n","30 000 n","30 x 10^3 n","30 × 10^3 n","30380 n","30400 n","30.38 kn","30.4 kn"],"points":3,"normalizer":"text"}]}'::jsonb, null, 3, 42),
  ('cie-igcse-cs-p3-q8aii', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(a)(ii) State what is meant by accelerates.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q8aii","points":1,"display":"increases in speed","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["increase","speed"],["gets","faster"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 1, 43),
  ('cie-igcse-cs-p3-q8aiii', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(a)(iii) Calculate the number of hours in 3.2 days.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q8aiii","points":1,"display":"76.8 h","status":"official","parts":[{"id":"answer","accepted":["76.8","76.8 h","76 h 48 min"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 44),
  ('cie-igcse-cs-p3-q8aiv', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(a)(iv) The Earth–Moon distance is 384 000 km. Calculate the spacecraft''s average speed using your answer to (a)(iii).', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q8aiv","points":2,"display":"5000 km/h","status":"official","parts":[{"id":"working","accepted":[],"keywords":[["384000","76.8"],["speed","distance","time"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":["5000","5000 km/h","5000 km h"],"points":2,"normalizer":"text"}]}'::jsonb, null, 2, 45),
  ('cie-igcse-cs-p3-q8av', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(a)(v) State whether radio waves travel faster, slower or at the same speed as visible light, and give a reason.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q8av","points":1,"display":"same speed; both are electromagnetic waves, which travel at the same speed","status":"official","parts":[{"id":"speed","accepted":["same","same speed","at the same speed"],"points":0.5,"normalizer":"text"},{"id":"reason","accepted":[],"keywords":[["both","electromagnetic","same","speed"],["all","electromagnetic","same","speed"]],"points":0.5,"normalizer":"keywords","reviewRecommended":true}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb, null, 1, 46),
  ('cie-igcse-cs-p3-q8b', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(b) State the name of the planet that orbits closest to the Sun.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q8b","points":1,"display":"Mercury","status":"official","parts":[{"id":"answer","accepted":["Mercury"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 47),
  ('cie-igcse-cs-p3-q8c', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(c) State the name of the galaxy that contains the Sun.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q8c","points":1,"display":"Milky Way / the Milky Way","status":"official","parts":[{"id":"answer","accepted":["Milky Way","the Milky Way"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 48),
  ('cie-igcse-cs-p3-q9a', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(a) Use Table 9.1 to state the electrical property of poly(ethene) and give a reason.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q9a","points":1,"display":"insulator, because it is a plastic/polymer and not a metal or carbon","status":"official","parts":[{"id":"property","accepted":["insulator"],"points":0.5,"normalizer":"text"},{"id":"reason","accepted":[],"keywords":[["plastic"],["polymer"],["not","metal"],["not","carbon"]],"points":0.5,"normalizer":"keywords","reviewRecommended":true}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb, null, 1, 49),
  ('cie-igcse-cs-p3-q9b', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(b) Predict what happens to a 0.9 g/cm³ poly(ethene) ball in water and in ethanol. Explain using Table 9.1.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q9b","points":2,"display":"It floats in water and sinks in ethanol because its density lies between theirs.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["water","float"],["floats","water"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":[],"keywords":[["ethanol","sink"],["sinks","ethanol"],["density","between","water","ethanol"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 50),
  ('cie-igcse-cs-p3-q9c', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(c) Identify which particle diagram shows ethanol and sulfur at 25 °C, and explain in terms of particles.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q9c","points":2,"display":"ethanol Y; sulfur X; a solid is regular/more closely packed and a liquid is irregular/less closely packed","status":"official","parts":[{"id":"ethanol","accepted":["Y"],"points":0.5,"normalizer":"text"},{"id":"sulfur","accepted":["X"],"points":0.5,"normalizer":"text"},{"id":"explanation","accepted":[],"keywords":[["sulfur","solid","ethanol","liquid"],["solid","regular","liquid","irregular"],["solid","closely","packed","liquid","less"]],"points":1,"normalizer":"keywords","reviewRecommended":true}]}'::jsonb, null, 2, 51),
  ('cie-igcse-cs-p3-q9di', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(d)(i) An aluminium mirror has a mass of 9.0 g and density 2.7 g/cm³. Calculate its volume.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p3-q9di","points":2,"display":"3.3 cm³","status":"official","parts":[{"id":"working","accepted":[],"keywords":[["9.0","2.7"],["volume","mass","density"]],"points":1,"normalizer":"keywords","reviewRecommended":true},{"id":"answer","accepted":["3.3","3.33","3.333","3.3 cm3","3.33 cm3","3.333 cm3"],"points":2,"normalizer":"text"}]}'::jsonb, null, 2, 52),
  ('cie-igcse-cs-p3-q9dii', 'cie-igcse-combined-science-paper-3-core', 'Physics 7–9', '(d)(ii) Draw the normal and place i at the angle of incidence. Then draw the reflected ray to show how the eye sees the image.', '{"source":"rayDiagram","id":"cie-igcse-cs-p3-q9dii","points":2,"display":"Normal and angle i; reflected ray to eye","status":"official","geometry":{"incidence":{"x":0.826,"y":0.485},"incidentSource":{"x":0.36,"y":0.1825},"eye":{"x":0.36,"y":0.8175},"normalTolerance":0.045,"labelRegion":{"minX":0.59,"maxX":0.78,"minY":0.34,"maxY":0.49},"eyeTolerance":0.085,"angleToleranceDegrees":10}}'::jsonb, null, 2, 53)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  points = excluded.points,
  position = excluded.position;

create or replace function normalize_answer(value text)
returns text
language sql
immutable
as $$
  select btrim(regexp_replace(lower(coalesce(value, '')), '[^a-z0-9]+', ' ', 'g'));
$$;

create or replace function public.normalize_math_answer(value text, mode text default 'text')
returns text
language sql
immutable
as $$
  select case
    when mode = 'englishExact' then btrim(regexp_replace(translate(translate(coalesce(value, ''), '‘’“”', concat(chr(39),chr(39),chr(34),chr(34))), chr(9)||chr(10)||chr(11)||chr(12)||chr(13)||chr(133)||chr(160)||chr(5760)||chr(8192)||chr(8193)||chr(8194)||chr(8195)||chr(8196)||chr(8197)||chr(8198)||chr(8199)||chr(8200)||chr(8201)||chr(8202)||chr(8232)||chr(8233)||chr(8239)||chr(8287)||chr(12288)||chr(65279), repeat(' ',25)), ' +', ' ', 'g'))
    when mode = 'englishText' then lower(btrim(regexp_replace(translate(translate(coalesce(value, ''), '‘’“”', concat(chr(39),chr(39),chr(34),chr(34))), chr(9)||chr(10)||chr(11)||chr(12)||chr(13)||chr(133)||chr(160)||chr(5760)||chr(8192)||chr(8193)||chr(8194)||chr(8195)||chr(8196)||chr(8197)||chr(8198)||chr(8199)||chr(8200)||chr(8201)||chr(8202)||chr(8232)||chr(8233)||chr(8239)||chr(8287)||chr(12288)||chr(65279), repeat(' ',25)), ' +', ' ', 'g')))
    when mode = 'time' then btrim(regexp_replace(regexp_replace(lower(coalesce(value, '')), '[\.\s]+', ':', 'g'), '[^0-9:]+', '', 'g'), ':')
    else btrim(regexp_replace(lower(coalesce(value, '')), '[^a-z0-9+]+', ' ', 'g'))
  end;
$$;

create or replace function math_part_scores(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
declare
  part_key jsonb;
  part_id text;
  mode text;
  possible numeric;
  raw_json jsonb;
  raw_text text;
  raw_norm text;
  expected_norm text;
  is_part_correct boolean;
  items jsonb := '[]'::jsonb;
begin
  for part_key in select value from jsonb_array_elements(coalesce(p_answer_key->'parts', '[]'::jsonb))
  loop
    part_id := part_key->>'id';
    mode := coalesce(part_key->>'normalizer', 'text');
    possible := coalesce((part_key->>'points')::numeric, 0);
    is_part_correct := false;
    raw_text := '';
    raw_norm := '';

    if mode in ('set', 'contains') then
      raw_json := coalesce(p_answers->p_question_id->part_id, '[]'::jsonb);
      if jsonb_typeof(raw_json) <> 'array' then
        raw_json := '[]'::jsonb;
      end if;

      select coalesce(string_agg(normalize_math_answer(value, 'text'), ',' order by normalize_math_answer(value, 'text')), '')
      into raw_norm
      from jsonb_array_elements_text(raw_json) as response(value);

      select coalesce(string_agg(normalize_math_answer(value, 'text'), ',' order by normalize_math_answer(value, 'text')), '')
      into expected_norm
      from jsonb_array_elements_text(coalesce(part_key->'accepted', '[]'::jsonb)) as accepted(value);

      select coalesce(string_agg(value, ', ' order by value), '')
      into raw_text
      from jsonb_array_elements_text(raw_json) as response(value);

      if mode = 'contains' then
        is_part_correct := exists (
          select 1
          from jsonb_array_elements_text(raw_json) as response(value)
          cross join jsonb_array_elements_text(coalesce(part_key->'accepted', '[]'::jsonb)) as accepted(value)
          where normalize_math_answer(response.value, 'text') = normalize_math_answer(accepted.value, 'text')
        );
      else
        is_part_correct := raw_norm <> '' and raw_norm = expected_norm;
      end if;
    elsif mode = 'keywords' then
      raw_text := case
        when part_id = 'answer' and jsonb_typeof(p_answers->p_question_id) = 'string'
          then coalesce(p_answers->>p_question_id, '')
        else coalesce(p_answers->p_question_id->>part_id, '')
      end;
      raw_norm := normalize_math_answer(raw_text, 'text');
      is_part_correct := raw_norm <> '' and exists (
        select 1
        from jsonb_array_elements(coalesce(part_key->'keywords', '[]'::jsonb)) as keyword_groups(group_value)
        where not exists (
          select 1
          from jsonb_array_elements_text(keyword_groups.group_value) as words(word)
          where position(normalize_math_answer(words.word, 'text') in raw_norm) = 0
        )
      );
    elsif mode = 'arrowDown' then
      raw_text := coalesce(p_answers->p_question_id->>part_id, '');
      raw_norm := normalize_math_answer(raw_text, 'text');
      is_part_correct := raw_norm = 'down';
    else
      raw_text := case
        when part_id = 'answer' and jsonb_typeof(p_answers->p_question_id) = 'string'
          then coalesce(p_answers->>p_question_id, '')
        else coalesce(p_answers->p_question_id->>part_id, '')
      end;
      raw_norm := normalize_math_answer(raw_text, mode);
      is_part_correct := raw_norm <> '' and exists (
        select 1
        from jsonb_array_elements_text(coalesce(part_key->'accepted', '[]'::jsonb)) as accepted(value)
        where normalize_math_answer(value, mode) = raw_norm
      );
    end if;

    items := items || jsonb_build_array(jsonb_build_object(
      'id', part_id,
      'response', raw_text,
      'score', case when is_part_correct then possible else 0 end,
      'possible', possible,
      'correct', is_part_correct,
      'normalizer', mode,
      'reviewRecommended', coalesce((part_key->>'reviewRecommended')::boolean, mode in ('keywords', 'arrowDown'))
    ));
  end loop;

  return jsonb_build_object('parts', items);
end;
$$;

create or replace function ray_coordinate(p_value text, p_axis integer)
returns numeric
language plpgsql
immutable
as $$
declare
  coordinate text;
begin
  coordinate := btrim(split_part(coalesce(p_value, ''), ',', p_axis));
  if coordinate !~ '^-?([0-9]+([.][0-9]*)?|[.][0-9]+)$' then
    return null;
  end if;
  return coordinate::numeric;
end;
$$;

create or replace function ray_diagram_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  geometry jsonb := coalesce(p_answer_key->'geometry', '{}'::jsonb);
  incidence_x numeric := coalesce((geometry->'incidence'->>'x')::numeric, 0);
  incidence_y numeric := coalesce((geometry->'incidence'->>'y')::numeric, 0);
  source_x numeric := coalesce((geometry->'incidentSource'->>'x')::numeric, 0);
  source_y numeric := coalesce((geometry->'incidentSource'->>'y')::numeric, 0);
  eye_x numeric := coalesce((geometry->'eye'->>'x')::numeric, 0);
  eye_y numeric := coalesce((geometry->'eye'->>'y')::numeric, 0);
  normal_tolerance numeric := coalesce((geometry->>'normalTolerance')::numeric, 0.045);
  eye_tolerance numeric := coalesce((geometry->>'eyeTolerance')::numeric, 0.085);
  angle_tolerance numeric := radians(coalesce((geometry->>'angleToleranceDegrees')::numeric, 10));
  normal_x numeric := ray_coordinate(response->>'normalEnd', 1);
  normal_y numeric := ray_coordinate(response->>'normalEnd', 2);
  label_x numeric := ray_coordinate(response->>'labelPoint', 1);
  label_y numeric := ray_coordinate(response->>'labelPoint', 2);
  reflected_x numeric := ray_coordinate(response->>'reflectedEnd', 1);
  reflected_y numeric := ray_coordinate(response->>'reflectedEnd', 2);
  normal_correct boolean;
  label_correct boolean;
  reaches_eye boolean;
  angle_correct boolean;
  incident_angle double precision;
  reflection_angle double precision;
begin
  normal_correct := normal_x is not null and normal_y is not null
    and normal_x < incidence_x
    and abs(normal_y - incidence_y) <= normal_tolerance;
  label_correct := label_x is not null and label_y is not null
    and label_x between (geometry->'labelRegion'->>'minX')::numeric and (geometry->'labelRegion'->>'maxX')::numeric
    and label_y between (geometry->'labelRegion'->>'minY')::numeric and (geometry->'labelRegion'->>'maxY')::numeric;
  reaches_eye := reflected_x is not null and reflected_y is not null
    and sqrt(power(reflected_x - eye_x, 2) + power(reflected_y - eye_y, 2)) <= eye_tolerance;
  incident_angle := atan2(abs(source_y - incidence_y)::double precision, abs(source_x - incidence_x)::double precision);
  reflection_angle := case
    when reflected_x is null or reflected_y is null then null
    else atan2(abs(reflected_y - incidence_y)::double precision, abs(reflected_x - incidence_x)::double precision)
  end;
  angle_correct := reflection_angle is not null and abs(reflection_angle - incident_angle) <= angle_tolerance;

  return jsonb_build_object(
    'parts', jsonb_build_array(
      jsonb_build_object(
        'id', 'normal-and-label',
        'response', concat_ws('; ', response->>'normalEnd', response->>'labelPoint'),
        'score', case when normal_correct and label_correct then 1 else 0 end,
        'possible', 1,
        'correct', normal_correct and label_correct,
        'normalCorrect', normal_correct,
        'labelCorrect', label_correct
      ),
      jsonb_build_object(
        'id', 'reflected-ray',
        'response', coalesce(response->>'reflectedEnd', ''),
        'score', case when reaches_eye and angle_correct then 1 else 0 end,
        'possible', 1,
        'correct', reaches_eye and angle_correct,
        'reachesEye', reaches_eye,
        'angleCorrect', angle_correct
      )
    )
  );
end;
$$;

create or replace function answer_response(p_answer_key jsonb, p_answers jsonb)
returns text
language plpgsql
stable
as $$
declare
  source_name text := p_answer_key->>'source';
begin
  if source_name = 'questionMap' then
    return coalesce(p_answers->>(p_answer_key->>'id'), '');
  elsif source_name = 'aiGrade' then
    return coalesce(p_answers->>(p_answer_key->>'id'), '');
  elsif source_name = 'aiSplitGrade' then
    return coalesce(p_answers->>(p_answer_key->>'id'), '');
  elsif source_name in ('mathMultiPart', 'rayDiagram') then
    return coalesce((p_answers->(p_answer_key->>'id'))::text, '');
  elsif source_name = 'connections' then
    return coalesce(p_answers->'connections'->>(p_answer_key->>'object'), '');
  elsif source_name = 'textAnswers' then
    return coalesce(p_answers->'textAnswers'->>(p_answer_key->>'id'), '');
  elsif source_name = 'choices' then
    return coalesce(p_answers->'choices'->>(p_answer_key->>'id'), '');
  elsif source_name = 'colours' then
    return coalesce(p_answers->'colours'->>(p_answer_key->>'region'), '');
  elsif source_name = 'rwAnswers' then
    return coalesce(p_answers->'rwAnswers'->>(p_answer_key->>'id'), '');
  end if;
  return '';
end;
$$;

create or replace function question_points(p_answer_key jsonb)
returns numeric
language sql
immutable
as $$
  select coalesce(nullif(p_answer_key->>'points', '')::numeric, 1);
$$;

create or replace function answer_score(p_question_id text, p_answer_key jsonb, p_response text, p_answers jsonb default '{}'::jsonb)
returns numeric
language plpgsql
stable
as $$
declare
  source_name text := p_answer_key->>'source';
  possible numeric := question_points(p_answer_key);
  raw_score numeric := 0;
  math_details jsonb;
  correct_count integer := 0;
begin
  if source_name = 'questionMap' then
    if normalize_answer(p_response) in (
      select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') as accepted(value)
    ) then
      return possible;
    end if;
    return 0;
  elsif source_name = 'aiGrade' then
    raw_score := coalesce((p_answers->'aiGrades'->p_question_id->>'score')::numeric, 0);
    return least(greatest(raw_score, 0), possible);
  elsif source_name = 'aiSplitGrade' then
    raw_score := coalesce((p_answers->'aiGrades'->p_question_id->>'score')::numeric, 0);
    return least(greatest(raw_score, 0), possible);
  elsif source_name = 'mathMultiPart' then
    math_details := math_part_scores(p_question_id, p_answer_key, p_answers);
    if p_answer_key ? 'scoreThresholds' then
      select count(*)
      into correct_count
      from jsonb_array_elements(coalesce(math_details->'parts', '[]'::jsonb)) as parts(value)
      where coalesce((value->>'correct')::boolean, false);

      select coalesce(max((value->>'points')::numeric), 0)
      into raw_score
      from jsonb_array_elements(coalesce(p_answer_key->'scoreThresholds', '[]'::jsonb)) as thresholds(value)
      where correct_count >= coalesce((value->>'minCorrect')::integer, 0);

      return least(greatest(raw_score, 0), possible);
    end if;
    select coalesce(sum((value->>'score')::numeric), 0)
    into raw_score
    from jsonb_array_elements(coalesce(math_details->'parts', '[]'::jsonb)) as parts(value);
    return least(greatest(raw_score, 0), possible);
  elsif source_name = 'rayDiagram' then
    math_details := ray_diagram_details(p_question_id, p_answer_key, p_answers);
    select coalesce(sum((value->>'score')::numeric), 0)
    into raw_score
    from jsonb_array_elements(coalesce(math_details->'parts', '[]'::jsonb)) as parts(value);
    return least(greatest(raw_score, 0), possible);
  elsif source_name = 'connections' then
    return case when p_response = p_answer_key->>'target' then possible else 0 end;
  elsif source_name = 'textAnswers' then
    if normalize_answer(p_response) in (
      select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') as accepted(value)
    ) then
      return possible;
    end if;
    return 0;
  elsif source_name = 'choices' then
    return case when p_response = p_answer_key->>'correct' then possible else 0 end;
  elsif source_name = 'colours' then
    return case when lower(p_response) = lower(p_answer_key->>'colour') then possible else 0 end;
  elsif source_name = 'rwAnswers' then
    if normalize_answer(p_response) in (
      select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') as accepted(value)
    ) then
      return possible;
    end if;
    return 0;
  end if;
  return 0;
end;
$$;

create or replace function is_correct_answer(p_question_id text, p_answer_key jsonb, p_response text, p_answers jsonb default '{}'::jsonb)
returns boolean
language plpgsql
stable
as $$
begin
  return answer_score(p_question_id, p_answer_key, p_response, p_answers) >= question_points(p_answer_key);
end;
$$;

create or replace function grading_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
begin
  if p_answer_key->>'source' in ('aiGrade', 'aiSplitGrade') then
    return coalesce(p_answers->'aiGrades'->p_question_id, '{}'::jsonb);
  elsif p_answer_key->>'source' = 'mathMultiPart' then
    return math_part_scores(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'rayDiagram' then
    return ray_diagram_details(p_question_id, p_answer_key, p_answers);
  end if;
  return '{}'::jsonb;
end;
$$;

create or replace function response_display(p_question_id text, p_answer_key jsonb, p_response text)
returns text
language plpgsql
stable
as $$
declare
  response_json jsonb;
  part_key jsonb;
  part_id text;
  raw_json jsonb;
  raw_text text;
  items text[] := array[]::text[];
begin
  if p_response is null or p_response = '' then
    return 'No answer';
  end if;
  if p_answer_key->>'source' = 'mathMultiPart' then
    response_json := p_response::jsonb;
    if response_json = '{}'::jsonb then
      return 'No answer';
    end if;
    if jsonb_typeof(response_json) = 'string' then
      return coalesce(response_json #>> '{}', 'No answer');
    end if;
    for part_key in select value from jsonb_array_elements(coalesce(p_answer_key->'parts', '[]'::jsonb))
    loop
      part_id := part_key->>'id';
      raw_json := response_json->part_id;
      if raw_json is null then
        raw_text := '';
      elsif jsonb_typeof(raw_json) = 'array' then
        select coalesce(string_agg(value, ', ' order by value), '')
        into raw_text
        from jsonb_array_elements_text(raw_json) as response(value);
      else
        raw_text := response_json->>part_id;
      end if;
      if coalesce(raw_text, '') <> '' then
        items := array_append(items, part_id || ': ' || raw_text);
      end if;
    end loop;
    if array_length(items, 1) is null then
      return 'No answer';
    end if;
    return array_to_string(items, '; ');
  end if;
  if p_answer_key->>'source' = 'rayDiagram' then
    response_json := p_response::jsonb;
    if response_json = '{}'::jsonb then
      return 'No answer';
    end if;
    return concat_ws(
      '; ',
      case when coalesce(response_json->>'normalEnd', '') <> '' then 'normal: ' || response_json->>'normalEnd' end,
      case when coalesce(response_json->>'labelPoint', '') <> '' then 'label i: ' || response_json->>'labelPoint' end,
      case when coalesce(response_json->>'reflectedEnd', '') <> '' then 'reflected ray: ' || response_json->>'reflectedEnd' end
    );
  end if;
  if p_answer_key->>'source' = 'choices' then
    return upper(p_response);
  end if;
  if p_answer_key->>'source' = 'colours' then
    return case lower(p_response)
      when '#ef4444' then 'red'
      when '#f97316' then 'orange'
      when '#facc15' then 'yellow'
      when '#22c55e' then 'green'
      when '#38bdf8' then 'blue'
      when '#a855f7' then 'purple'
      when '#f472b6' then 'pink'
      when '#8b5a2b' then 'brown'
      else p_response
    end;
  end if;
  return p_response;
end;
$$;
-- CIE IGCSE Combined Science 0653/06 Alternative to Practical specimen paper.
-- Idempotent: safe to reapply after the base schema and earlier CIE patches.

insert into public.tests (id, title, subject, level, status, total_points, app_path)
values (
  'cie-igcse-combined-science-paper-6-alternative-to-practical',
  'CIE IGCSE Combined Science Paper 6 Alternative to Practical',
  'Combined Science',
  'Alternative to Practical',
  'active',
  40,
  '/tests/cie-igcse-combined-science-paper-6-alternative-to-practical/start'
)
on conflict (id) do update set
  title = excluded.title,
  subject = excluded.subject,
  level = excluded.level,
  status = excluded.status,
  total_points = excluded.total_points,
  app_path = excluded.app_path;

insert into public.test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
  ('cie-igcse-cs-p6-q1a', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Biology Questions 1-2', '(a) Make a large biological drawing of the cut surface of the apple shown in Fig. 1.1.',
   '{"source":"biologicalDrawing","id":"cie-igcse-cs-p6-q1a","points":3,"display":"Large smooth outline; five star-like core sections with pip details","status":"official"}'::jsonb, null, 3, 1),
  ('cie-igcse-cs-p6-q1bi', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Biology Questions 1-2', '(b)(i) Record the volume of apple juice remaining in the syringe in experiment 3.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q1bi","points":1,"display":"1.4 cm3","status":"official","parts":[{"id":"remaining","accepted":["1.4","1.4 cm3"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 2),
  ('cie-igcse-cs-p6-q1bii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Biology Questions 1-2', '(b)(ii) Calculate the volume of apple juice added to the DCPIP in experiment 3.',
   '{"source":"dependent","id":"cie-igcse-cs-p6-q1bii","points":1,"display":"8.6 cm3 (ECF from (b)(i))","status":"official","rule":{"type":"subtractFrom","sourceQuestionId":"cie-igcse-cs-p6-q1bi","sourceField":"remaining","minuend":10,"tolerance":0.05}}'::jsonb, null, 1, 3),
  ('cie-igcse-cs-p6-q1biii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Biology Questions 1-2', '(b)(iii) Calculate the average volume of apple juice added.',
   '{"source":"dependent","id":"cie-igcse-cs-p6-q1biii","points":1,"display":"8.9 cm3 (ECF from (b)(ii))","status":"official","rule":{"type":"mean","sourceQuestionId":"cie-igcse-cs-p6-q1bii","fixedValues":[8.7,8.5],"decimalPlaces":1,"tolerance":0.05,"accepted":["8.9"]}}'::jsonb, null, 1, 4),
  ('cie-igcse-cs-p6-q1biv', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Biology Questions 1-2', '(b)(iv) Suggest why the student repeats the experiment.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q1biv","points":1,"display":"Minimise random error by averaging, or identify anomalous results","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["minimise","random","error"],["reduce","random","error"],["identify","anomal"],["spot","anomal"],["average","reliable"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 5),
  ('cie-igcse-cs-p6-q2', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Biology Questions 1-2', 'Plan an investigation to determine the relationship between light intensity and the volume of oxygen gas produced by an aquatic plant.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q2","points":7,"display":"One valid point from each category, then two additional distinct points","status":"official","scoringStrategy":"investigationPlan","parts":[
     {"id":"apparatus","accepted":[],"keywords":[["lamp"],["light","source"],["led"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"apparatus"},
     {"id":"apparatus","accepted":[],"keywords":[["gas","syringe"],["measuring","cylinder"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"apparatus"},
     {"id":"apparatus","accepted":[],"keywords":[["stopwatch"],["timer"],["ruler"],["light","meter"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"apparatus"},
     {"id":"method","accepted":[],"keywords":[["plant","light","oxygen"],["place","lamp","plant"],["collect","gas"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"method"},
     {"id":"method","accepted":[],"keywords":[["water","electric","keep","away"],["water","electric","dry"],["hot","lamp","heat","shield"],["hot","lamp","glove"],["hot","lamp","do not touch"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"method"},
     {"id":"measurements","accepted":[],"keywords":[["vary","distance"],["change","distance"],["vary","brightness"],["change","brightness"],["number","lamp"],["light","intensity","record"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"measurements"},
     {"id":"measurements","accepted":[],"keywords":[["volume","gas"],["volume","oxygen"],["water","displacement"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"measurements"},
     {"id":"controls","accepted":[],"keywords":[["carbon dioxide"],["co2","concentration"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"controls"},
     {"id":"controls","accepted":[],"keywords":[["temperature","water"],["water","temperature"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"controls"},
     {"id":"controls","accepted":[],"keywords":[["wavelength"],["colour","light"],["same","plant"],["time","same"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"controls"},
     {"id":"processing","accepted":[],"keywords":[["volume","time"],["volume","per","second"],["rate","oxygen"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"processing"},
     {"id":"processing","accepted":[],"keywords":[["repeat","anomal"],["repeat","mean"],["repeat","average"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"processing"},
     {"id":"processing","accepted":[],"keywords":[["graph","volume","light","intensity"],["plot","volume","intensity"]],"points":1,"normalizer":"keywords","reviewRecommended":false,"category":"processing"}
   ]}'::jsonb, null, 7, 6),

  ('cie-igcse-cs-p6-q3ai', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Chemistry Question 3', '(a)(i) Identify the gas that gives a squeaky pop with a lighted splint.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q3ai","points":1,"display":"hydrogen","status":"official","parts":[{"id":"answer","accepted":["hydrogen","h2"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 7),
  ('cie-igcse-cs-p6-q3aii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Chemistry Question 3', '(a)(ii) Suggest one observation that shows the reaction is faster.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q3aii","points":1,"display":"More rapid fizzing, or the solid disappears more quickly","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["fizz","more"],["bubble","faster"],["effervescence","more"],["solid","disappear","faster"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 8),
  ('cie-igcse-cs-p6-q3aiii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Chemistry Question 3', '(a)(iii) Suggest both possible identities of the cation produced from metal F.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q3aiii","points":1,"display":"zinc ions and calcium ions","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["zinc","calcium"],["zn","ca"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 9),
  ('cie-igcse-cs-p6-q3bi', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Chemistry Question 3', '(b)(i) Record the stopwatch readings for 5 cm3 and 25 cm3 of gas.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q3bi","points":2,"display":"10 s; 57 s","status":"official","parts":[{"id":"first","accepted":["10","10 s","10 seconds"],"points":1,"normalizer":"text"},{"id":"last","accepted":["57","57 s","57 seconds"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 10),
  ('cie-igcse-cs-p6-q3bii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Chemistry Question 3', '(b)(ii) State the independent variable and dependent variable.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q3bii","points":1,"display":"volume of gas collected; time taken","status":"official","parts":[{"id":"independent","accepted":[],"keywords":[["volume","gas"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"dependent","accepted":[],"keywords":[["time","taken"],["time"]],"points":1,"normalizer":"keywords","reviewRecommended":false}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb, null, 1, 11),
  ('cie-igcse-cs-p6-q3biiiiv', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Chemistry Question 3', '(b)(iii)-(iv) Plot volume of gas against time and draw a line of best fit.',
   '{"source":"practicalGraph","id":"cie-igcse-cs-p6-q3biiiiv","points":4,"display":"Correct axes, scale, five points and best-fit line","status":"official","sourceQuestionId":"cie-igcse-cs-p6-q3bi","sourceFields":{"first":"first","last":"last"},"fixedXValues":[10,22,34,46,57],"yValues":[5,10,15,20,25],"correctAxes":{"xQuantity":"time taken","xUnit":"s","yQuantity":"volume of gas collected","yUnit":"cm3"},"pointTolerance":0.025}'::jsonb, null, 4, 12),
  ('cie-igcse-cs-p6-q3bv', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Chemistry Question 3', '(b)(v) Describe the relationship between volume of gas collected and time taken.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q3bv","points":1,"display":"As volume increases, time taken increases","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["volume","increase","time","increase"],["more","gas","longer","time"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 13),
  ('cie-igcse-cs-p6-q3bvi', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Chemistry Question 3', '(b)(vi) Suggest one source of error in measuring the time.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q3bvi","points":1,"display":"Watching volume and stopwatch together, or delay starting the stopwatch","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["look","volume","stopwatch","same","time"],["reaction","start","stopwatch","delay"],["human","reaction","time"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 14),
  ('cie-igcse-cs-p6-q3bvii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Chemistry Question 3', '(b)(vii) Suggest one way to measure gas volume more accurately.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q3bvii","points":1,"display":"Use a gas syringe, or mix separated reactants inside the stoppered tube","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["gas","syringe"],["reactants","separate","stopper"],["mix","inside","stoppered"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 15),

  ('cie-igcse-cs-p6-q4ai', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Physics Question 4', '(a)(i) Draw a double-headed arrow to show length L and label it L.',
   '{"source":"diagramAnnotation","id":"cie-igcse-cs-p6-q4ai","variant":"doubleArrow","points":1,"display":"Double-headed length arrow labelled L","status":"official","geometry":{"variant":"doubleArrow","start":{"x":0.11,"y":0.18},"end":{"x":0.94,"y":0.18},"endpointTolerance":0.1,"labelRegion":{"minX":0.42,"maxX":0.64,"minY":0.24,"maxY":0.58},"label":"L"}}'::jsonb, null, 1, 16),
  ('cie-igcse-cs-p6-q4aii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Physics Question 4', '(a)(ii) Measure width w and thickness t to the nearest 0.1 cm.',
   '{"source":"virtualMeasurement","id":"cie-igcse-cs-p6-q4aii","points":2,"display":"w = 2.5 cm; t = 0.5 cm","status":"official","measurements":[{"id":"w","expected":2.5,"tolerance":0.15,"calibration":3.5,"unit":"cm"},{"id":"t","expected":0.5,"tolerance":0.1,"calibration":1.1,"unit":"cm"}]}'::jsonb, null, 2, 17),
  ('cie-igcse-cs-p6-q4aiii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Physics Question 4', '(a)(iii) State why measurements should not be recorded to the nearest 0.01 cm.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q4aiii","points":1,"display":"The ruler has a precision or smallest division of 0.1 cm","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["ruler","precision","0.1"],["smallest","division","0.1"],["millimetre","division"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 18),
  ('cie-igcse-cs-p6-q4aiv', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Physics Question 4', '(a)(iv) Calculate volume V = L x w x t.',
   '{"source":"dependent","id":"cie-igcse-cs-p6-q4aiv","points":1,"display":"125 cm3 (ECF)","status":"official","rule":{"type":"product","factors":[{"value":100},{"sourceQuestionId":"cie-igcse-cs-p6-q4aii","measurementId":"w","measurementCalibration":3.5},{"sourceQuestionId":"cie-igcse-cs-p6-q4aii","measurementId":"t","measurementCalibration":1.1}],"tolerance":0.6}}'::jsonb, null, 1, 19),
  ('cie-igcse-cs-p6-q4bi', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Physics Question 4', '(b)(i) Calculate distance x1.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q4bi","points":1,"display":"7.1 cm","status":"official","parts":[{"id":"answer","accepted":["7.1","7.1 cm"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 20),
  ('cie-igcse-cs-p6-q4bii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Physics Question 4', '(b)(ii) Calculate distance x2.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q4bii","points":1,"display":"14.2 cm","status":"official","parts":[{"id":"answer","accepted":["14.2","14.2 cm"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 21),
  ('cie-igcse-cs-p6-q4biii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Physics Question 4', '(b)(iii) Calculate mass M = 5(x1 + x2).',
   '{"source":"dependent","id":"cie-igcse-cs-p6-q4biii","points":1,"display":"106.5 g (106, 107 and 110 accepted; ECF)","status":"official","rule":{"type":"scaledSum","sourceQuestionIds":["cie-igcse-cs-p6-q4bi","cie-igcse-cs-p6-q4bii"],"multiplier":5,"tolerance":0.6,"accepted":["106","107","110"]}}'::jsonb, null, 1, 22),
  ('cie-igcse-cs-p6-q4ci', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Physics Question 4', '(c)(i) Name the apparatus shown in Fig. 4.4.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q4ci","points":1,"display":"electronic balance / top-pan balance","status":"official","parts":[{"id":"answer","accepted":["balance","electronic balance","top pan balance","top-pan balance"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 23),
  ('cie-igcse-cs-p6-q4cii', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Physics Question 4', '(c)(ii) State the type of error shown.',
   '{"source":"mathMultiPart","id":"cie-igcse-cs-p6-q4cii","points":1,"display":"zero / systematic / calibration error","status":"official","parts":[{"id":"answer","accepted":["zero error","systematic error","calibration error","zero","systematic","calibration"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 24),
  ('cie-igcse-cs-p6-q4d', 'cie-igcse-combined-science-paper-6-alternative-to-practical', 'Physics Question 4', '(d) Calculate density to two significant figures and give the unit.',
   '{"source":"dependent","id":"cie-igcse-cs-p6-q4d","points":3,"display":"0.85 g/cm3 (ECF)","status":"official","rule":{"type":"density","massQuestionId":"cie-igcse-cs-p6-q4biii","volumeQuestionId":"cie-igcse-cs-p6-q4aiv","valueField":"value","unitField":"unit","significantFigures":2,"unitAccepted":["g/cm3","g cm-3","g/cm³","g cm⁻³"],"tolerance":0.005}}'::jsonb, null, 3, 25)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  points = excluded.points,
  position = excluded.position;

delete from public.test_questions
where test_id = 'cie-igcse-combined-science-paper-6-alternative-to-practical'
  and id not in (
    'cie-igcse-cs-p6-q1a', 'cie-igcse-cs-p6-q1bi', 'cie-igcse-cs-p6-q1bii', 'cie-igcse-cs-p6-q1biii', 'cie-igcse-cs-p6-q1biv', 'cie-igcse-cs-p6-q2',
    'cie-igcse-cs-p6-q3ai', 'cie-igcse-cs-p6-q3aii', 'cie-igcse-cs-p6-q3aiii', 'cie-igcse-cs-p6-q3bi', 'cie-igcse-cs-p6-q3bii', 'cie-igcse-cs-p6-q3biiiiv', 'cie-igcse-cs-p6-q3bv', 'cie-igcse-cs-p6-q3bvi', 'cie-igcse-cs-p6-q3bvii',
    'cie-igcse-cs-p6-q4ai', 'cie-igcse-cs-p6-q4aii', 'cie-igcse-cs-p6-q4aiii', 'cie-igcse-cs-p6-q4aiv', 'cie-igcse-cs-p6-q4bi', 'cie-igcse-cs-p6-q4bii', 'cie-igcse-cs-p6-q4biii', 'cie-igcse-cs-p6-q4ci', 'cie-igcse-cs-p6-q4cii', 'cie-igcse-cs-p6-q4d'
  );

create or replace function p6_answer_number(p_answers jsonb, p_question_id text, p_field text default 'answer')
returns numeric
language plpgsql
immutable
as $$
declare
  value_json jsonb := p_answers->p_question_id;
  value_text text;
  numeric_text text;
begin
  if value_json is null then return null; end if;
  if jsonb_typeof(value_json) = 'string' then
    value_text := value_json #>> '{}';
  else
    value_text := value_json->>p_field;
  end if;
  numeric_text := substring(replace(coalesce(value_text, ''), ',', '') from '-?[0-9]+[.]?[0-9]*');
  if numeric_text is null or numeric_text = '' then return null; end if;
  return numeric_text::numeric;
exception when invalid_text_representation then
  return null;
end;
$$;

create or replace function p6_measurement_value(p_answers jsonb, p_question_id text, p_measurement_id text, p_calibration numeric)
returns numeric
language plpgsql
immutable
as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  start_x numeric := ray_coordinate(response->>(p_measurement_id || 'Start'), 1);
  start_y numeric := ray_coordinate(response->>(p_measurement_id || 'Start'), 2);
  end_x numeric := ray_coordinate(response->>(p_measurement_id || 'End'), 1);
  end_y numeric := ray_coordinate(response->>(p_measurement_id || 'End'), 2);
begin
  if start_x is null or start_y is null or end_x is null or end_y is null then return null; end if;
  return sqrt(power(start_x - end_x, 2) + power(start_y - end_y, 2)) * p_calibration;
end;
$$;

create or replace function p6_dependent_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
declare
  rule jsonb := p_answer_key->'rule';
  rule_type text := rule->>'type';
  response jsonb := coalesce(p_answers->p_question_id, '""'::jsonb);
  response_value numeric := p6_answer_number(p_answers, p_question_id, case when rule_type = 'density' then rule->>'valueField' else 'answer' end);
  expected numeric;
  source_value numeric;
  factor jsonb;
  source_id_text text;
  factor_value numeric;
  possible numeric := question_points(p_answer_key);
  tolerance numeric := coalesce((rule->>'tolerance')::numeric, 0.05);
  is_correct boolean := false;
  sum_value numeric := 0;
  unit_text text;
  unit_correct boolean := false;
  significant_correct boolean := false;
  calculation_correct boolean := false;
  rounded_expected numeric;
  significant_count integer := 0;
  clean_digits text;
begin
  if rule_type = 'subtractFrom' then
    source_value := p6_answer_number(p_answers, rule->>'sourceQuestionId', coalesce(rule->>'sourceField', 'answer'));
    if source_value is not null then expected := (rule->>'minuend')::numeric - source_value; end if;
  elsif rule_type = 'mean' then
    source_value := p6_answer_number(p_answers, rule->>'sourceQuestionId', coalesce(rule->>'sourceField', 'answer'));
    if source_value is not null then
      select (coalesce(sum(value::numeric), 0) + source_value) / (count(*) + 1)
      into expected
      from jsonb_array_elements_text(rule->'fixedValues') as fixed(value);
      if rule ? 'decimalPlaces' then expected := round(expected, (rule->>'decimalPlaces')::integer); end if;
    end if;
  elsif rule_type = 'product' then
    expected := 1;
    for factor in select value from jsonb_array_elements(rule->'factors')
    loop
      if factor ? 'value' then
        factor_value := (factor->>'value')::numeric;
      elsif factor ? 'measurementId' then
        factor_value := p6_measurement_value(
          p_answers,
          factor->>'sourceQuestionId',
          factor->>'measurementId',
          coalesce((factor->>'measurementCalibration')::numeric, 1)
        );
      else
        factor_value := p6_answer_number(p_answers, factor->>'sourceQuestionId', coalesce(factor->>'sourceField', 'answer'));
      end if;
      if factor_value is null then expected := null; exit; end if;
      expected := expected * factor_value;
    end loop;
  elsif rule_type = 'scaledSum' then
    for source_id_text in select value from jsonb_array_elements_text(rule->'sourceQuestionIds')
    loop
      factor_value := p6_answer_number(p_answers, source_id_text, 'answer');
      if factor_value is null then expected := null; exit; end if;
      sum_value := sum_value + factor_value;
      expected := sum_value * (rule->>'multiplier')::numeric;
    end loop;
  elsif rule_type = 'density' then
    source_value := p6_answer_number(p_answers, rule->>'massQuestionId', 'answer');
    factor_value := p6_answer_number(p_answers, rule->>'volumeQuestionId', 'answer');
    if source_value is not null and factor_value is not null and factor_value <> 0 then expected := source_value / factor_value; end if;
    if expected is not null then
      rounded_expected := round(expected, (rule->>'significantFigures')::integer - ceil(log(10, abs(expected)))::integer);
    end if;
    calculation_correct := response_value is not null and expected is not null and (
      abs(response_value - expected) <= tolerance or abs(response_value - rounded_expected) <= tolerance
    );
    clean_digits := regexp_replace(coalesce(response->>(rule->>'valueField'), ''), '[^0-9.]', '', 'g');
    clean_digits := regexp_replace(clean_digits, '^0*[.]?0*', '');
    significant_count := length(replace(clean_digits, '.', ''));
    significant_correct := response_value is not null and rounded_expected is not null and
      abs(response_value - rounded_expected) <= tolerance and significant_count = (rule->>'significantFigures')::integer;
    unit_text := coalesce(response->>(rule->>'unitField'), '');
    unit_correct := exists (
      select 1 from jsonb_array_elements_text(rule->'unitAccepted') accepted(value)
      where normalize_math_answer(value, 'text') = normalize_math_answer(unit_text, 'text')
    );
    return jsonb_build_object('parts', jsonb_build_array(
      jsonb_build_object('id', 'calculation', 'score', case when calculation_correct then 1 else 0 end, 'possible', 1, 'correct', calculation_correct, 'expected', expected),
      jsonb_build_object('id', 'significant-figures', 'score', case when significant_correct then 1 else 0 end, 'possible', 1, 'correct', significant_correct, 'expected', rounded_expected),
      jsonb_build_object('id', 'unit', 'score', case when unit_correct then 1 else 0 end, 'possible', 1, 'correct', unit_correct, 'response', unit_text)
    ));
  end if;

  is_correct := response_value is not null and expected is not null and abs(response_value - expected) <= tolerance;
  if not is_correct and rule ? 'accepted' then
    is_correct := exists (
      select 1 from jsonb_array_elements_text(rule->'accepted') accepted(value)
      where normalize_math_answer(value, 'text') = normalize_math_answer(
        case when jsonb_typeof(response) = 'string' then response #>> '{}' else response->>'answer' end,
        'text'
      )
    );
  end if;
  return jsonb_build_object('parts', jsonb_build_array(
    jsonb_build_object('id', 'answer', 'score', case when is_correct then possible else 0 end, 'possible', possible, 'correct', is_correct, 'expected', expected, 'ecf', expected is not null)
  ));
end;
$$;

create or replace function p6_virtual_measurement_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
declare
  measurement jsonb;
  measured numeric;
  is_correct boolean;
  items jsonb := '[]'::jsonb;
begin
  for measurement in select value from jsonb_array_elements(p_answer_key->'measurements')
  loop
    measured := p6_measurement_value(p_answers, p_question_id, measurement->>'id', (measurement->>'calibration')::numeric);
    is_correct := measured is not null and abs(measured - (measurement->>'expected')::numeric) <= (measurement->>'tolerance')::numeric;
    items := items || jsonb_build_array(jsonb_build_object(
      'id', measurement->>'id', 'score', case when is_correct then 1 else 0 end, 'possible', 1,
      'correct', is_correct, 'measured', measured, 'expected', (measurement->>'expected')::numeric, 'unit', measurement->>'unit'
    ));
  end loop;
  return jsonb_build_object('parts', items);
end;
$$;

create or replace function p6_double_arrow_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  geometry jsonb := p_answer_key->'geometry';
  sx numeric := ray_coordinate(response->>'start', 1);
  sy numeric := ray_coordinate(response->>'start', 2);
  ex numeric := ray_coordinate(response->>'end', 1);
  ey numeric := ray_coordinate(response->>'end', 2);
  lx numeric := ray_coordinate(response->>'label', 1);
  ly numeric := ray_coordinate(response->>'label', 2);
  tolerance numeric := (geometry->>'endpointTolerance')::numeric;
  endpoints_correct boolean;
  label_correct boolean;
  is_correct boolean;
begin
  endpoints_correct := sx is not null and sy is not null and ex is not null and ey is not null and (
    (
      sqrt(power(sx - (geometry->'start'->>'x')::numeric, 2) + power(sy - (geometry->'start'->>'y')::numeric, 2)) <= tolerance and
      sqrt(power(ex - (geometry->'end'->>'x')::numeric, 2) + power(ey - (geometry->'end'->>'y')::numeric, 2)) <= tolerance
    ) or (
      sqrt(power(sx - (geometry->'end'->>'x')::numeric, 2) + power(sy - (geometry->'end'->>'y')::numeric, 2)) <= tolerance and
      sqrt(power(ex - (geometry->'start'->>'x')::numeric, 2) + power(ey - (geometry->'start'->>'y')::numeric, 2)) <= tolerance
    )
  );
  label_correct := lx is not null and ly is not null and
    lx between (geometry->'labelRegion'->>'minX')::numeric and (geometry->'labelRegion'->>'maxX')::numeric and
    ly between (geometry->'labelRegion'->>'minY')::numeric and (geometry->'labelRegion'->>'maxY')::numeric;
  is_correct := endpoints_correct and label_correct;
  return jsonb_build_object('parts', jsonb_build_array(jsonb_build_object(
    'id', 'doubleArrow', 'score', case when is_correct then 1 else 0 end, 'possible', 1, 'correct', is_correct,
    'endpointsCorrect', endpoints_correct, 'labelCorrect', label_correct
  )));
end;
$$;

create or replace function p6_practical_graph_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  source_id text := p_answer_key->>'sourceQuestionId';
  x_max numeric := nullif(response->>'xMax', '')::numeric;
  y_max numeric := nullif(response->>'yMax', '')::numeric;
  first_x numeric := p6_answer_number(p_answers, source_id, p_answer_key->'sourceFields'->>'first');
  last_x numeric := p6_answer_number(p_answers, source_id, p_answer_key->'sourceFields'->>'last');
  x_values numeric[] := array[]::numeric[];
  y_values numeric[] := array[]::numeric[];
  i integer;
  expected_x numeric;
  expected_y numeric;
  entered_x numeric;
  entered_y numeric;
  axes_correct boolean;
  scale_correct boolean;
  points_correct boolean := true;
  line_correct boolean := false;
  line_start_x numeric := ray_coordinate(response->>'lineStart', 1);
  line_start_y numeric := ray_coordinate(response->>'lineStart', 2);
  line_end_x numeric := ray_coordinate(response->>'lineEnd', 1);
  line_end_y numeric := ray_coordinate(response->>'lineEnd', 2);
  first_expected_x numeric;
  first_expected_y numeric;
  last_expected_x numeric;
  last_expected_y numeric;
  tolerance numeric := (p_answer_key->>'pointTolerance')::numeric;
begin
  select array_agg(value::numeric order by ordinality) into x_values
  from jsonb_array_elements_text(p_answer_key->'fixedXValues') with ordinality fixed(value, ordinality);
  select array_agg(value::numeric order by ordinality) into y_values
  from jsonb_array_elements_text(p_answer_key->'yValues') with ordinality fixed(value, ordinality);
  if first_x is not null then x_values[1] := first_x; end if;
  if last_x is not null then x_values[array_length(x_values, 1)] := last_x; end if;

  axes_correct :=
    normalize_math_answer(response->>'xQuantity', 'text') = normalize_math_answer(p_answer_key->'correctAxes'->>'xQuantity', 'text') and
    normalize_math_answer(response->>'xUnit', 'text') = normalize_math_answer(p_answer_key->'correctAxes'->>'xUnit', 'text') and
    normalize_math_answer(response->>'yQuantity', 'text') = normalize_math_answer(p_answer_key->'correctAxes'->>'yQuantity', 'text') and
    normalize_math_answer(response->>'yUnit', 'text') = normalize_math_answer(p_answer_key->'correctAxes'->>'yUnit', 'text');
  scale_correct := x_max is not null and y_max is not null and
    x_max >= (select max(value) from unnest(x_values) values(value)) and
    y_max >= (select max(value) from unnest(y_values) values(value)) and
    (select max(value) from unnest(x_values) values(value)) / x_max > 0.5 and
    (select max(value) from unnest(y_values) values(value)) / y_max > 0.5;

  if not scale_correct then points_correct := false; end if;
  for i in 1..array_length(x_values, 1)
  loop
    expected_x := 0.13 + (x_values[i] / x_max) * (0.95 - 0.13);
    expected_y := 0.87 - (y_values[i] / y_max) * (0.87 - 0.07);
    entered_x := ray_coordinate(response->>('p' || (i - 1)), 1);
    entered_y := ray_coordinate(response->>('p' || (i - 1)), 2);
    if entered_x is null or entered_y is null or sqrt(power(entered_x - expected_x, 2) + power(entered_y - expected_y, 2)) > tolerance then
      points_correct := false;
    end if;
    if i = 1 then first_expected_x := expected_x; first_expected_y := expected_y; end if;
    if i = array_length(x_values, 1) then last_expected_x := expected_x; last_expected_y := expected_y; end if;
  end loop;
  line_correct := points_correct and line_start_x is not null and line_start_y is not null and line_end_x is not null and line_end_y is not null and
    line_start_x < line_end_x and line_start_y > line_end_y and
    annotation_segment_distance(first_expected_x, first_expected_y, line_start_x, line_start_y, line_end_x, line_end_y) <= 0.055 and
    annotation_segment_distance(last_expected_x, last_expected_y, line_start_x, line_start_y, line_end_x, line_end_y) <= 0.055;
  return jsonb_build_object('parts', jsonb_build_array(
    jsonb_build_object('id', 'axes', 'score', case when axes_correct then 1 else 0 end, 'possible', 1, 'correct', axes_correct),
    jsonb_build_object('id', 'scale', 'score', case when scale_correct then 1 else 0 end, 'possible', 1, 'correct', scale_correct),
    jsonb_build_object('id', 'plots', 'score', case when points_correct then 1 else 0 end, 'possible', 1, 'correct', points_correct, 'ecfTimes', to_jsonb(x_values)),
    jsonb_build_object('id', 'best-fit-line', 'score', case when line_correct then 1 else 0 end, 'possible', 1, 'correct', line_correct)
  ));
exception when invalid_text_representation or division_by_zero then
  return jsonb_build_object('parts', jsonb_build_array(
    jsonb_build_object('id', 'axes', 'score', 0, 'possible', 1, 'correct', false),
    jsonb_build_object('id', 'scale', 'score', 0, 'possible', 1, 'correct', false),
    jsonb_build_object('id', 'plots', 'score', 0, 'possible', 1, 'correct', false),
    jsonb_build_object('id', 'best-fit-line', 'score', 0, 'possible', 1, 'correct', false)
  ));
end;
$$;

create or replace function p6_biological_drawing_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  stroke_text text;
  mode text;
  point_text text;
  point_count integer;
  total_points integer := 0;
  outline_count integer := 0;
  core_count integer := 0;
  pip_count integer := 0;
  min_x numeric;
  max_x numeric;
  min_y numeric;
  max_y numeric;
  area numeric;
  largest_area numeric := 0;
  largest_points integer := 0;
  largest_closed boolean := false;
  largest_smoothness numeric := 999;
  cx numeric;
  cy numeric;
  radius numeric;
  path_length numeric;
  sector integer;
  core_sectors integer[] := array[]::integer[];
  size_correct boolean;
  quality_correct boolean;
  detail_correct boolean;
begin
  for stroke_text in select value from jsonb_array_elements_text(coalesce(response->'strokes', '[]'::jsonb)) strokes(value)
  loop
    mode := split_part(stroke_text, ':', 1);
    select count(*), min(ray_coordinate(value, 1)), max(ray_coordinate(value, 1)), min(ray_coordinate(value, 2)), max(ray_coordinate(value, 2)),
           avg(ray_coordinate(value, 1)), avg(ray_coordinate(value, 2))
    into point_count, min_x, max_x, min_y, max_y, cx, cy
    from string_to_table(split_part(stroke_text, ':', 2), ';') points(value)
    where ray_coordinate(value, 1) is not null and ray_coordinate(value, 2) is not null;
    total_points := total_points + point_count;
    if mode = 'outline' then
      outline_count := outline_count + 1;
      area := coalesce((max_x - min_x) * (max_y - min_y), 0);
      if area > largest_area then
        largest_area := area;
        largest_points := point_count;
        largest_closed := sqrt(
          power(ray_coordinate(split_part(split_part(stroke_text, ':', 2), ';', 1), 1) - ray_coordinate(reverse(split_part(reverse(split_part(stroke_text, ':', 2)), ';', 1)), 1), 2) +
          power(ray_coordinate(split_part(split_part(stroke_text, ':', 2), ';', 1), 2) - ray_coordinate(reverse(split_part(reverse(split_part(stroke_text, ':', 2)), ';', 1)), 2), 2)
        ) <= 0.09;
        select coalesce(sum(sqrt(power(x - prior_x, 2) + power(y - prior_y, 2))), 0), avg(sqrt(power(x - cx, 2) + power(y - cy, 2)))
        into path_length, radius
        from (
          select ray_coordinate(value, 1) x, ray_coordinate(value, 2) y,
                 lag(ray_coordinate(value, 1)) over (order by ordinality) prior_x,
                 lag(ray_coordinate(value, 2)) over (order by ordinality) prior_y
          from string_to_table(split_part(stroke_text, ':', 2), ';') with ordinality points(value, ordinality)
        ) path;
        largest_smoothness := case when radius > 0 then path_length / (2 * pi() * radius) else 999 end;
      end if;
    elsif mode = 'core' then
      core_count := core_count + 1;
      sector := mod(floor(((atan2((cy - 0.5)::double precision, (cx - 0.5)::double precision) + pi()) / (2 * pi())) * 5)::integer, 5);
      if not sector = any(core_sectors) then core_sectors := array_append(core_sectors, sector); end if;
    elsif mode = 'pip' then
      pip_count := pip_count + 1;
    end if;
  end loop;
  size_correct := largest_area > 0.5;
  quality_correct := largest_points >= 18 and largest_closed and largest_smoothness <= 2.7 and outline_count <= 3 and total_points <= 900;
  detail_correct := core_count >= 5 and pip_count >= 2 and coalesce(array_length(core_sectors, 1), 0) >= 4;
  return jsonb_build_object('parts', jsonb_build_array(
    jsonb_build_object('id', 'size', 'score', case when size_correct then 1 else 0 end, 'possible', 1, 'correct', size_correct, 'occupiesMoreThanHalf', size_correct),
    jsonb_build_object('id', 'quality', 'score', case when quality_correct then 1 else 0 end, 'possible', 1, 'correct', quality_correct, 'outlineClosed', largest_closed, 'outlineSmooth', largest_smoothness <= 2.7, 'noDenseShading', outline_count <= 3 and total_points <= 900),
    jsonb_build_object('id', 'detail', 'score', case when detail_correct then 1 else 0 end, 'possible', 1, 'correct', detail_correct, 'coreSections', core_count, 'pipDetails', pip_count)
  ));
end;
$$;

create or replace function answer_response(p_answer_key jsonb, p_answers jsonb)
returns text
language plpgsql
stable
as $$
declare
  source_name text := p_answer_key->>'source';
begin
  if source_name = 'questionMap' then return coalesce(p_answers->>(p_answer_key->>'id'), '');
  elsif source_name in ('aiGrade', 'aiSplitGrade') then return coalesce(p_answers->>(p_answer_key->>'id'), '');
  elsif source_name in ('mathMultiPart', 'rayDiagram', 'diagramAnnotation', 'biologicalDrawing', 'practicalGraph', 'virtualMeasurement', 'dependent') then
    return coalesce((p_answers->(p_answer_key->>'id'))::text, '');
  elsif source_name = 'connections' then return coalesce(p_answers->'connections'->>(p_answer_key->>'object'), '');
  elsif source_name = 'textAnswers' then return coalesce(p_answers->'textAnswers'->>(p_answer_key->>'id'), '');
  elsif source_name = 'choices' then return coalesce(p_answers->'choices'->>(p_answer_key->>'id'), '');
  elsif source_name = 'colours' then return coalesce(p_answers->'colours'->>(p_answer_key->>'region'), '');
  elsif source_name = 'rwAnswers' then return coalesce(p_answers->'rwAnswers'->>(p_answer_key->>'id'), '');
  end if;
  return '';
end;
$$;

create or replace function answer_score(p_question_id text, p_answer_key jsonb, p_response text, p_answers jsonb default '{}'::jsonb)
returns numeric
language plpgsql
stable
as $$
declare
  source_name text := p_answer_key->>'source';
  possible numeric := question_points(p_answer_key);
  raw_score numeric := 0;
  details jsonb;
  correct_count integer := 0;
  category_count integer := 0;
begin
  if source_name = 'questionMap' then
    return case when normalize_answer(p_response) in (select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') accepted(value)) then possible else 0 end;
  elsif source_name in ('aiGrade', 'aiSplitGrade') then
    return least(greatest(coalesce((p_answers->'aiGrades'->p_question_id->>'score')::numeric, 0), 0), possible);
  elsif source_name = 'mathMultiPart' then
    details := math_part_scores(p_question_id, p_answer_key, p_answers);
    if p_answer_key->>'scoringStrategy' = 'investigationPlan' then
      select count(distinct key_part.value->>'category'), count(*)
      into category_count, correct_count
      from jsonb_array_elements(p_answer_key->'parts') with ordinality key_part(value, ordinality)
      join jsonb_array_elements(details->'parts') with ordinality scored(value, ordinality) using (ordinality)
      where coalesce((scored.value->>'correct')::boolean, false);
      raw_score := case when category_count < 5 then category_count else 5 + least(2, greatest(0, correct_count - 5)) end;
      return least(raw_score, possible);
    elsif p_answer_key ? 'scoreThresholds' then
      select count(*) into correct_count from jsonb_array_elements(details->'parts') parts(value) where coalesce((value->>'correct')::boolean, false);
      select coalesce(max((value->>'points')::numeric), 0) into raw_score
      from jsonb_array_elements(p_answer_key->'scoreThresholds') thresholds(value)
      where correct_count >= coalesce((value->>'minCorrect')::integer, 0);
      return least(raw_score, possible);
    end if;
  elsif source_name = 'rayDiagram' then details := ray_diagram_details(p_question_id, p_answer_key, p_answers);
  elsif source_name = 'diagramAnnotation' then
    details := case when p_answer_key->>'variant' = 'doubleArrow'
      then p6_double_arrow_details(p_question_id, p_answer_key, p_answers)
      else diagram_annotation_details(p_question_id, p_answer_key, p_answers) end;
  elsif source_name = 'biologicalDrawing' then details := p6_biological_drawing_details(p_question_id, p_answer_key, p_answers);
  elsif source_name = 'practicalGraph' then details := p6_practical_graph_details(p_question_id, p_answer_key, p_answers);
  elsif source_name = 'virtualMeasurement' then details := p6_virtual_measurement_details(p_question_id, p_answer_key, p_answers);
  elsif source_name = 'dependent' then details := p6_dependent_details(p_question_id, p_answer_key, p_answers);
  elsif source_name = 'connections' then return case when p_response = p_answer_key->>'target' then possible else 0 end;
  elsif source_name in ('textAnswers', 'rwAnswers') then
    return case when normalize_answer(p_response) in (select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') accepted(value)) then possible else 0 end;
  elsif source_name = 'choices' then return case when p_response = p_answer_key->>'correct' then possible else 0 end;
  elsif source_name = 'colours' then return case when lower(p_response) = lower(p_answer_key->>'colour') then possible else 0 end;
  else return 0;
  end if;
  select coalesce(sum((value->>'score')::numeric), 0) into raw_score from jsonb_array_elements(coalesce(details->'parts', '[]'::jsonb)) parts(value);
  return least(greatest(raw_score, 0), possible);
end;
$$;

create or replace function grading_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
begin
  if p_answer_key->>'source' in ('aiGrade', 'aiSplitGrade') then return coalesce(p_answers->'aiGrades'->p_question_id, '{}'::jsonb);
  elsif p_answer_key->>'source' = 'mathMultiPart' then return math_part_scores(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'rayDiagram' then return ray_diagram_details(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'diagramAnnotation' then
    return case when p_answer_key->>'variant' = 'doubleArrow'
      then p6_double_arrow_details(p_question_id, p_answer_key, p_answers)
      else diagram_annotation_details(p_question_id, p_answer_key, p_answers) end;
  elsif p_answer_key->>'source' = 'biologicalDrawing' then return p6_biological_drawing_details(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'practicalGraph' then return p6_practical_graph_details(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'virtualMeasurement' then return p6_virtual_measurement_details(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'dependent' then return p6_dependent_details(p_question_id, p_answer_key, p_answers);
  end if;
  return '{}'::jsonb;
end;
$$;

create or replace function response_display(p_question_id text, p_answer_key jsonb, p_response text)
returns text
language plpgsql
stable
as $$
declare
  response_json jsonb;
  part_key jsonb;
  part_id text;
  raw_json jsonb;
  raw_text text;
  items text[] := array[]::text[];
begin
  if p_response is null or p_response = '' then return 'No answer'; end if;
  if p_answer_key->>'source' in ('mathMultiPart', 'dependent') then
    response_json := p_response::jsonb;
    if response_json = '{}'::jsonb then return 'No answer'; end if;
    if jsonb_typeof(response_json) = 'string' then return coalesce(response_json #>> '{}', 'No answer'); end if;
    for part_key in select value from jsonb_array_elements(coalesce(p_answer_key->'parts', '[]'::jsonb))
    loop
      part_id := part_key->>'id';
      raw_json := response_json->part_id;
      if raw_json is null then raw_text := '';
      elsif jsonb_typeof(raw_json) = 'array' then select coalesce(string_agg(value, ', '), '') into raw_text from jsonb_array_elements_text(raw_json) response(value);
      else raw_text := response_json->>part_id;
      end if;
      if coalesce(raw_text, '') <> '' then items := array_append(items, part_id || ': ' || raw_text); end if;
    end loop;
    if array_length(items, 1) is null then
      select coalesce(string_agg(key || ': ' || (value #>> '{}'), '; '), 'No answer') into raw_text from jsonb_each(response_json);
      return raw_text;
    end if;
    return array_to_string(items, '; ');
  elsif p_answer_key->>'source' in ('rayDiagram', 'diagramAnnotation', 'biologicalDrawing', 'practicalGraph', 'virtualMeasurement') then
    response_json := p_response::jsonb;
    if response_json = '{}'::jsonb then return 'No answer'; end if;
    return case p_answer_key->>'source'
      when 'biologicalDrawing' then 'Biological drawing recorded'
      when 'practicalGraph' then 'Graph response recorded'
      when 'virtualMeasurement' then 'Virtual measurements recorded'
      else initcap(coalesce(p_answer_key->>'variant', 'diagram')) || ' annotation recorded'
    end;
  elsif p_answer_key->>'source' = 'choices' then return upper(p_response);
  end if;
  return p_response;
end;
$$;

-- SPIP Year 8 Math Pre-test: official 2018 Stage 7 Paper 2 content and scoring.
insert into public.tests (id, title, subject, level, status, total_points, app_path)
values ('spip-year-8-math-pre', 'SPIP Year 8 Math Pre-test', 'Math', 'SPIP Year 8', 'active', 45, '/tests/spip-year-8-math-pre/start')
on conflict (id) do update set
  title = excluded.title,
  subject = excluded.subject,
  level = excluded.level,
  status = excluded.status,
  total_points = excluded.total_points,
  app_path = excluded.app_path;

delete from public.test_questions where test_id = 'spip-year-8-math-pre';

insert into public.test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position) values
('spip-y8m-q1a','spip-year-8-math-pre','Questions 1-7','(a) Write down a multiple of 12 from the list.','{"source":"mathMultiPart","id":"spip-y8m-q1a","points":1,"display":"48","parts":[{"id":"answer","accepted":["48"],"points":1}]}'::jsonb,null,1,1),
('spip-y8m-q1b','spip-year-8-math-pre','Questions 1-7','(b) Write down a prime number from the list.','{"source":"mathMultiPart","id":"spip-y8m-q1b","points":1,"display":"19","parts":[{"id":"answer","accepted":["19"],"points":1}]}'::jsonb,null,1,2),
('spip-y8m-q1c','spip-year-8-math-pre','Questions 1-7','(c) Write down a square number from the list.','{"source":"mathMultiPart","id":"spip-y8m-q1c","points":1,"display":"25","parts":[{"id":"answer","accepted":["25"],"points":1}]}'::jsonb,null,1,3),
('spip-y8m-q2','spip-year-8-math-pre','Questions 1-7','A formula used in science is v = u + at. Work out v when u = 7, a = 5 and t = 9.','{"source":"mathMultiPart","id":"spip-y8m-q2","points":2,"display":"52","parts":[{"id":"answer","accepted":["52","52.0"],"points":2}]}'::jsonb,null,2,4),
('spip-y8m-q3','spip-year-8-math-pre','Questions 1-7','Find the number of 14-seat buses needed for 47 students.','{"source":"mathMultiPart","id":"spip-y8m-q3","points":1,"display":"4 buses","parts":[{"id":"answer","accepted":["4","4 buses"],"points":1}]}'::jsonb,null,1,5),
('spip-y8m-q4a','spip-year-8-math-pre','Questions 1-7','(a) Name the smallest and largest estimates.','{"source":"mathMultiPart","id":"spip-y8m-q4a","points":1,"display":"Hassan; Jamila","scoreThresholds":[{"minCorrect":2,"points":1}],"parts":[{"id":"smallest","accepted":["hassan","h"],"points":1},{"id":"largest","accepted":["jamila","j"],"points":1}]}'::jsonb,null,1,6),
('spip-y8m-q4b','spip-year-8-math-pre','Questions 1-7','(b) Name the person whose estimate is closest to 0.68 kg.','{"source":"mathMultiPart","id":"spip-y8m-q4b","points":1,"display":"Anastasia","parts":[{"id":"answer","accepted":["anastasia"],"points":1}]}'::jsonb,null,1,7),
('spip-y8m-q5a','spip-year-8-math-pre','Questions 1-7','(a) Divide the triangle into a trapezium and equilateral triangle.','{"source":"geometryConstruction","id":"spip-y8m-q5a","points":1,"display":"Correct triangle partition","variant":"trianglePartition","partition":"trapeziumTriangle","triangle":[{"x":0.087,"y":0.473},{"x":0.863,"y":0.024},{"x":0.863,"y":0.923}],"subdivisions":6,"endpointTolerance":0.035}'::jsonb,null,1,8),
('spip-y8m-q5b','spip-year-8-math-pre','Questions 1-7','(b) Divide the triangle into a rhombus and two equilateral triangles.','{"source":"geometryConstruction","id":"spip-y8m-q5b","points":1,"display":"Correct rhombus and triangle partition","variant":"trianglePartition","partition":"rhombusTwoTriangles","triangle":[{"x":0.087,"y":0.473},{"x":0.863,"y":0.024},{"x":0.863,"y":0.923}],"endpointTolerance":0.035}'::jsonb,null,1,9),
('spip-y8m-q6','spip-year-8-math-pre','Questions 1-7','The scale shows measurements in kilograms. Write down scale reading (kg) and measurement (g).','{"source":"dependent","id":"spip-y8m-q6","points":2,"display":"0.65 kg = 650 g","rule":{"type":"fieldConversion","sourceField":"reading","targetField":"grams","multiplier":1000,"sourceAccepted":["0.65",".65"],"fullCreditAccepted":["650"],"tolerance":0.01}}'::jsonb,null,2,10),
('spip-y8m-q7','spip-year-8-math-pre','Questions 1-7','Name the solid with 5 faces, 9 edges and 6 vertices.','{"source":"mathMultiPart","id":"spip-y8m-q7","points":1,"display":"Triangular prism","parts":[{"id":"answer","accepted":["triangular prism","triangle prism","trianglar prism"],"points":1}]}'::jsonb,null,1,11),
('spip-y8m-q8a','spip-year-8-math-pre','Questions 8-14','(a) Write down the range of marks.','{"source":"mathMultiPart","id":"spip-y8m-q8a","points":1,"display":"6","parts":[{"id":"answer","accepted":["6"],"points":1}]}'::jsonb,null,1,12),
('spip-y8m-q8b','spip-year-8-math-pre','Questions 8-14','(b) Find the total number of students.','{"source":"mathMultiPart","id":"spip-y8m-q8b","points":1,"display":"31","parts":[{"id":"answer","accepted":["31"],"points":1}]}'::jsonb,null,1,13),
('spip-y8m-q8c','spip-year-8-math-pre','Questions 8-14','(c) Find the median mark.','{"source":"mathMultiPart","id":"spip-y8m-q8c","points":1,"display":"8","parts":[{"id":"answer","accepted":["8"],"points":1}]}'::jsonb,null,1,14),
('spip-y8m-q9','spip-year-8-math-pre','Questions 8-14','Complete the missing digits in the subtraction.','{"source":"mathMultiPart","id":"spip-y8m-q9","points":2,"display":"42.33 - 14.39 = 27.94","scoreThresholds":[{"minCorrect":2,"points":1},{"minCorrect":3,"points":2}],"parts":[{"id":"top","accepted":["4"],"points":1},{"id":"middle","accepted":["3"],"points":1},{"id":"bottom","accepted":["4"],"points":1}]}'::jsonb,null,2,15),
('spip-y8m-q10','spip-year-8-math-pre','Questions 8-14','Find the order of rotational symmetry for each of these two-dimensional shapes. The first one has been done for you.','{"source":"mathMultiPart","id":"spip-y8m-q10","points":2,"display":"1; 6; 3","scoreThresholds":[{"minCorrect":2,"points":1},{"minCorrect":3,"points":2}],"parts":[{"id":"shape2","accepted":["1"],"points":1},{"id":"shape3","accepted":["6"],"points":1},{"id":"shape4","accepted":["3"],"points":1}]}'::jsonb,null,2,16),
('spip-y8m-q11','spip-year-8-math-pre','Questions 8-14','Find the orange juice in 10 litres mixed in the ratio 3:1.','{"source":"mathMultiPart","id":"spip-y8m-q11","points":2,"display":"7.5 litres","scoringStrategy":"highestCorrect","parts":[{"id":"working","accepted":[],"normalizer":"keywords","keywords":[["10","4"],["2.5"],["3/4","10"]],"points":1,"reviewRecommended":false},{"id":"answer","accepted":["7.5","7.5 litres","7.5l","7 1/2"],"points":2}]}'::jsonb,null,2,17),
('spip-y8m-q12','spip-year-8-math-pre','Questions 8-14','Draw the line x = 2.','{"source":"geometryConstruction","id":"spip-y8m-q12","points":1,"display":"Vertical line x = 2 across the grid","variant":"coordinateLine","start":{"x":0.685,"y":0.091},"end":{"x":0.685,"y":0.831},"endpointTolerance":0.025}'::jsonb,null,1,18),
('spip-y8m-q13','spip-year-8-math-pre','Questions 8-14','Explain why class 7P did not do better than 7T.','{"source":"mathMultiPart","id":"spip-y8m-q13","points":1,"display":"7T has the higher mean","parts":[{"id":"answer","accepted":[],"normalizer":"keywords","keywords":[["7t","higher","mean"],["7t","4","average"],["7p","less consistent"],["range","not","better"]],"points":1,"reviewRecommended":true}]}'::jsonb,null,1,19),
('spip-y8m-q14','spip-year-8-math-pre','Questions 8-14','Complete the train journey table.','{"source":"mathMultiPart","id":"spip-y8m-q14","points":2,"display":"4 hours 30 minutes; 21:40","parts":[{"id":"duration","accepted":["4 hours 30 minutes","4 h 30 min","4hr30min","270 minutes","4.5 hours"],"points":1},{"id":"departure","accepted":["21:40","2140","21.40","9:40 pm","9.40 pm"],"normalizer":"time","points":1}]}'::jsonb,null,2,20),
('spip-y8m-q15','spip-year-8-math-pre','Questions 15-21','Select the survey questions relevant to comparing sports time by gender.','{"source":"mathMultiPart","id":"spip-y8m-q15","points":1,"display":"Gender and weekly sports hours","parts":[{"id":"selected","accepted":["gender","hours"],"normalizer":"set","points":1}]}'::jsonb,null,1,21),
('spip-y8m-q16','spip-year-8-math-pre','Questions 15-21','Find the surface area of a cube with side 5 cm.','{"source":"mathMultiPart","id":"spip-y8m-q16","points":2,"display":"150 cm2","parts":[{"id":"answer","accepted":["150","150 cm2","150 cm²"],"points":2}]}'::jsonb,null,2,22),
('spip-y8m-q17','spip-year-8-math-pre','Questions 15-21','Find vertex D of rectangle ABCD.','{"source":"mathMultiPart","id":"spip-y8m-q17","points":1,"display":"(1, 2)","scoreThresholds":[{"minCorrect":2,"points":1}],"parts":[{"id":"x","accepted":["1"],"points":1},{"id":"y","accepted":["2"],"points":1}]}'::jsonb,null,1,23),
('spip-y8m-q18','spip-year-8-math-pre','Questions 15-21','Decide whether Aiko must have the larger number and explain.','{"source":"mathMultiPart","id":"spip-y8m-q18","points":1,"display":"No, with a valid counterexample or range","scoreThresholds":[{"minCorrect":2,"points":1}],"parts":[{"id":"decision","accepted":["no"],"points":1},{"id":"reason","accepted":[],"normalizer":"keywords","keywords":[["1568","1900"],["1500","1900"],["aiko","1500"],["1850","1950","1500","2500"]],"points":1,"reviewRecommended":true}]}'::jsonb,null,1,24),
('spip-y8m-q19','spip-year-8-math-pre','Questions 15-21','Complete the units for the two time formulas.','{"source":"mathMultiPart","id":"spip-y8m-q19","points":1,"display":"days; weeks","scoreThresholds":[{"minCorrect":2,"points":1}],"parts":[{"id":"first","accepted":["days","day"],"points":1},{"id":"second","accepted":["weeks","week"],"points":1}]}'::jsonb,null,1,25),
('spip-y8m-q20','spip-year-8-math-pre','Questions 15-21','Find angle COD.','{"source":"mathMultiPart","id":"spip-y8m-q20","points":1,"display":"50 degrees","parts":[{"id":"answer","accepted":["50","50°","50 degrees"],"points":1}]}'::jsonb,null,1,26),
('spip-y8m-q21','spip-year-8-math-pre','Questions 15-21','Complete the statements about the red and green dice.','{"source":"mathMultiPart","id":"spip-y8m-q21","points":1,"display":"green; green","scoreThresholds":[{"minCorrect":2,"points":1}],"parts":[{"id":"even","accepted":["green"],"points":1},{"id":"impossible","accepted":["green"],"points":1}]}'::jsonb,null,1,27),
('spip-y8m-q22','spip-year-8-math-pre','Questions 22-27','Find the perimeter expression.','{"source":"mathMultiPart","id":"spip-y8m-q22","points":1,"display":"4q + 2p","parts":[{"id":"answer","accepted":["4q+2p","2p+4q","2(p+2q)","q+q+q+q+p+p"],"normalizer":"linearExpression","points":1}]}'::jsonb,null,1,28),
('spip-y8m-q23','spip-year-8-math-pre','Questions 22-27','Find the mean of 3, 4, 5, 2.5 and 6.','{"source":"mathMultiPart","id":"spip-y8m-q23","points":2,"display":"4.1","parts":[{"id":"answer","accepted":["4.1","4.10"],"points":2}]}'::jsonb,null,2,29),
('spip-y8m-q24','spip-year-8-math-pre','Questions 22-27','Show that the percentage of women owning bicycles is less than the percentage of men.','{"source":"mathMultiPart","id":"spip-y8m-q24","points":2,"display":"Women 71.42%; men 73.33%","parts":[{"id":"women","accepted":["71","71%","71.4","71.42","71.43","0.71","0.714","0.7142"],"points":1},{"id":"men","accepted":["73","73%","73.3","73.33","0.73","0.733","0.7333"],"points":1}]}'::jsonb,null,2,30),
('spip-y8m-q25','spip-year-8-math-pre','Questions 22-27','Find the area remaining after removing the rectangle.','{"source":"mathMultiPart","id":"spip-y8m-q25","points":3,"display":"3.94 m2","parts":[{"id":"answer","accepted":["3.94","3.94 m2","3.94 m²"],"points":3}]}'::jsonb,null,3,31),
('spip-y8m-q26','spip-year-8-math-pre','Questions 22-27','The diagram shows two sides of a regular pentagon. Draw three more straight lines to complete the pentagon.','{"source":"geometryConstruction","id":"spip-y8m-q26","points":2,"display":"Complete regular pentagon with 6 cm sides and 108 degree angles (2 marks or 0)","variant":"regularPentagon","givenVertices":[{"x":0.176,"y":0.07},{"x":0.679,"y":0.07},{"x":0.835,"y":0.622}],"aspectRatio":0.867,"sideTolerance":0.008,"angleToleranceDegrees":1,"closeTolerance":0.025}'::jsonb,null,2,32),
('spip-y8m-q27','spip-year-8-math-pre','Questions 22-27','Find the difference between 7/10 and 5/8 as a decimal.','{"source":"mathMultiPart","id":"spip-y8m-q27","points":1,"display":"0.075","parts":[{"id":"answer","accepted":["0.075",".075","-0.075","-.075"],"points":1}]}'::jsonb,null,1,33);

create or replace function public.spip_math_point(p_value text, p_axis integer)
returns numeric language sql immutable as $$
  select case when btrim(split_part(coalesce(p_value, ''), ',', p_axis)) ~ '^-?([0-9]+([.][0-9]*)?|[.][0-9]+)$'
    then btrim(split_part(p_value, ',', p_axis))::numeric else null end;
$$;

create or replace function public.spip_math_numeric_value(p_value text)
returns numeric language plpgsql immutable as $$
declare matched text;
begin
  matched := substring(replace(coalesce(p_value,''),',','') from '-?([0-9]+([.][0-9]*)?|[.][0-9]+)');
  return case when matched is null then null else matched::numeric end;
end;
$$;

create or replace function public.spip_math_distance(p_left text, p_right text, p_y_scale numeric default 1)
returns numeric language sql immutable as $$
  select sqrt(power(spip_math_point(p_left, 1) - spip_math_point(p_right, 1), 2) + power((spip_math_point(p_left, 2) - spip_math_point(p_right, 2)) * p_y_scale, 2));
$$;

create or replace function public.spip_math_same_segment(p_segment text, p_start text, p_end text, p_tolerance numeric)
returns boolean language sql immutable as $$
  select case when position(';' in coalesce(p_segment, '')) = 0 then false else
    (spip_math_distance(split_part(p_segment, ';', 1), p_start) <= p_tolerance and spip_math_distance(split_part(p_segment, ';', 2), p_end) <= p_tolerance)
    or (spip_math_distance(split_part(p_segment, ';', 1), p_end) <= p_tolerance and spip_math_distance(split_part(p_segment, ';', 2), p_start) <= p_tolerance) end;
$$;

create or replace function public.spip_math_interpolate(p_start jsonb, p_end jsonb, p_ratio numeric)
returns text language sql immutable as $$
  select ((p_start->>'x')::numeric + ((p_end->>'x')::numeric - (p_start->>'x')::numeric) * p_ratio)::text || ',' ||
    ((p_start->>'y')::numeric + ((p_end->>'y')::numeric - (p_start->>'y')::numeric) * p_ratio)::text;
$$;

create or replace function public.spip_math_angle(p_previous text, p_vertex text, p_next text, p_y_scale numeric)
returns numeric language plpgsql immutable as $$
declare
  ax double precision := (spip_math_point(p_previous,1) - spip_math_point(p_vertex,1))::double precision;
  ay double precision := ((spip_math_point(p_previous,2) - spip_math_point(p_vertex,2)) * p_y_scale)::double precision;
  bx_value double precision := (spip_math_point(p_next,1) - spip_math_point(p_vertex,1))::double precision;
  by_value double precision := ((spip_math_point(p_next,2) - spip_math_point(p_vertex,2)) * p_y_scale)::double precision;
  denominator double precision;
begin
  denominator := sqrt(ax*ax + ay*ay) * sqrt(bx_value*bx_value + by_value*by_value);
  if denominator = 0 then return 0; end if;
  return degrees(acos(greatest(-1::double precision, least(1::double precision, (ax*bx_value + ay*by_value) / denominator))))::numeric;
end;
$$;

create or replace function public.spip_y8_math_geometry_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  segments jsonb := coalesce(response->'segments', '[]'::jsonb);
  variant text := p_answer_key->>'variant';
  tolerance numeric := coalesce((p_answer_key->>'endpointTolerance')::numeric, 0.035);
  triangle jsonb := p_answer_key->'triangle';
  a jsonb; b jsonb; c jsonb;
  target_start text; target_end text; segment text;
  ratio numeric; vertex integer; step integer; correct boolean := false;
  midpoint_ab text; midpoint_ac text; midpoint_bc text;
  target_sets text[][];
  set_pair text[]; matches integer;
  first_segment text; second_segment text; third_segment text;
  given_a text; given_b text; given_c text;
  y_scale numeric; base_length numeric; side_tolerance numeric; angle_tolerance numeric; close_tolerance numeric;
  partial_correct boolean := false; full_correct boolean := false; sides_correct boolean := false; angles_correct boolean := false; connected boolean := false; closes_shape boolean := false;
begin
  if variant = 'trianglePartition' then
    if jsonb_array_length(segments) <> (case when p_answer_key->>'partition' = 'trapeziumTriangle' then 1 else 2 end) then
      return jsonb_build_object('parts', jsonb_build_array(jsonb_build_object('id',p_answer_key->>'partition','score',0,'possible',1,'correct',false)));
    end if;
    a := triangle->0; b := triangle->1; c := triangle->2;
    if p_answer_key->>'partition' = 'trapeziumTriangle' then
      segment := segments->>0;
      for vertex in 0..2 loop
        for step in 1..coalesce((p_answer_key->>'subdivisions')::integer,6)-1 loop
          ratio := step::numeric / coalesce((p_answer_key->>'subdivisions')::numeric,6);
          if vertex = 0 then target_start := spip_math_interpolate(a,b,ratio); target_end := spip_math_interpolate(a,c,ratio);
          elsif vertex = 1 then target_start := spip_math_interpolate(b,a,ratio); target_end := spip_math_interpolate(b,c,ratio);
          else target_start := spip_math_interpolate(c,a,ratio); target_end := spip_math_interpolate(c,b,ratio); end if;
          if spip_math_same_segment(segment,target_start,target_end,tolerance) then correct := true; end if;
        end loop;
      end loop;
    else
      midpoint_ab := spip_math_interpolate(a,b,0.5); midpoint_ac := spip_math_interpolate(a,c,0.5); midpoint_bc := spip_math_interpolate(b,c,0.5);
      target_sets := array[
        array[midpoint_ab||';'||midpoint_ac, midpoint_ab||';'||midpoint_bc],
        array[midpoint_ab||';'||midpoint_ac, midpoint_ac||';'||midpoint_bc],
        array[midpoint_ab||';'||midpoint_bc, midpoint_ac||';'||midpoint_bc]
      ];
      foreach set_pair slice 1 in array target_sets loop
        matches := 0;
        foreach target_start in array set_pair loop
          if exists (select 1 from jsonb_array_elements_text(segments) s(value) where spip_math_same_segment(s.value,split_part(target_start,';',1),split_part(target_start,';',2),tolerance)) then matches := matches + 1; end if;
        end loop;
        if matches = 2 then correct := true; end if;
      end loop;
    end if;
    return jsonb_build_object('parts',jsonb_build_array(jsonb_build_object('id',p_answer_key->>'partition','score',case when correct then 1 else 0 end,'possible',1,'correct',correct,'segmentCount',jsonb_array_length(segments))));
  elsif variant = 'coordinateLine' then
    if jsonb_array_length(segments) = 1 then
      correct := spip_math_same_segment(segments->>0,(p_answer_key->'start'->>'x')||','||(p_answer_key->'start'->>'y'),(p_answer_key->'end'->>'x')||','||(p_answer_key->'end'->>'y'),tolerance);
    end if;
    return jsonb_build_object('parts',jsonb_build_array(jsonb_build_object('id','line','score',case when correct then 1 else 0 end,'possible',1,'correct',correct,'fullGridCoverage',correct,'xPositionCorrect',correct)));
  end if;

  given_a := (p_answer_key->'givenVertices'->0->>'x')||','||(p_answer_key->'givenVertices'->0->>'y');
  given_b := (p_answer_key->'givenVertices'->1->>'x')||','||(p_answer_key->'givenVertices'->1->>'y');
  given_c := (p_answer_key->'givenVertices'->2->>'x')||','||(p_answer_key->'givenVertices'->2->>'y');
  y_scale := (p_answer_key->>'aspectRatio')::numeric; side_tolerance := (p_answer_key->>'sideTolerance')::numeric;
  angle_tolerance := (p_answer_key->>'angleToleranceDegrees')::numeric; close_tolerance := (p_answer_key->>'closeTolerance')::numeric;
  base_length := spip_math_distance(given_a,given_b,y_scale);
  if jsonb_array_length(segments) > 0 then
    first_segment := segments->>0;
    partial_correct := spip_math_distance(split_part(first_segment,';',1),given_c) <= close_tolerance
      and abs(spip_math_distance(split_part(first_segment,';',1),split_part(first_segment,';',2),y_scale)-base_length) <= side_tolerance
      and abs(spip_math_angle(given_b,given_c,split_part(first_segment,';',2),y_scale)-108) <= angle_tolerance;
  end if;
  if jsonb_array_length(segments) = 3 then
    first_segment := segments->>0; second_segment := segments->>1; third_segment := segments->>2;
    connected := spip_math_distance(split_part(first_segment,';',2),split_part(second_segment,';',1)) <= close_tolerance and spip_math_distance(split_part(second_segment,';',2),split_part(third_segment,';',1)) <= close_tolerance;
    sides_correct := abs(spip_math_distance(split_part(first_segment,';',1),split_part(first_segment,';',2),y_scale)-base_length) <= side_tolerance
      and abs(spip_math_distance(split_part(second_segment,';',1),split_part(second_segment,';',2),y_scale)-base_length) <= side_tolerance
      and abs(spip_math_distance(split_part(third_segment,';',1),split_part(third_segment,';',2),y_scale)-base_length) <= side_tolerance;
    angles_correct := abs(spip_math_angle(split_part(first_segment,';',1),split_part(first_segment,';',2),split_part(second_segment,';',2),y_scale)-108) <= angle_tolerance
      and abs(spip_math_angle(split_part(second_segment,';',1),split_part(second_segment,';',2),split_part(third_segment,';',2),y_scale)-108) <= angle_tolerance;
    closes_shape := spip_math_distance(split_part(third_segment,';',2),given_a) <= close_tolerance;
    full_correct := partial_correct and connected and sides_correct and angles_correct and closes_shape;
  end if;
  return jsonb_build_object('parts',jsonb_build_array(
    jsonb_build_object('id','complete-pentagon','score',case when full_correct then 2 else 0 end,'possible',2,'correct',full_correct,'firstSideCorrect',partial_correct,'connected',connected,'allSidesCorrect',sides_correct,'internalAnglesCorrect',angles_correct,'closesShape',closes_shape)
  ));
end;
$$;

create or replace function public.spip_y8_math_dependent_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable as $$
declare
  response jsonb := coalesce(p_answers->p_question_id,'{}'::jsonb);
  rule jsonb := p_answer_key->'rule';
  source_value numeric; target_value numeric; multiplier numeric; tolerance numeric;
  source_correct boolean := false; conversion_correct boolean := false; full_correct boolean := false;
begin
  if rule->>'type' <> 'fieldConversion' then return p6_dependent_details(p_question_id,p_answer_key,p_answers); end if;
  source_value := spip_math_numeric_value(response->>(rule->>'sourceField'));
  target_value := spip_math_numeric_value(response->>(rule->>'targetField'));
  multiplier := (rule->>'multiplier')::numeric; tolerance := coalesce((rule->>'tolerance')::numeric,0.001);
  source_correct := source_value is not null and exists (select 1 from jsonb_array_elements_text(coalesce(rule->'sourceAccepted','[]'::jsonb)) a(value) where abs(source_value-a.value::numeric)<=tolerance);
  full_correct := target_value is not null and exists (select 1 from jsonb_array_elements_text(rule->'fullCreditAccepted') a(value) where abs(target_value-a.value::numeric)<=tolerance);
  conversion_correct := full_correct or (source_value is not null and target_value is not null and abs(target_value-source_value*multiplier)<=tolerance);
  return jsonb_build_object('parts',jsonb_build_array(
    jsonb_build_object('id','conversion','score',case when source_correct or conversion_correct then 1 else 0 end,'possible',1,'correct',source_correct or conversion_correct),
    jsonb_build_object('id','final-answer','score',case when full_correct then 1 else 0 end,'possible',1,'correct',full_correct)
  ));
end;
$$;

create or replace function public.spip_linear_signature(p_value text)
returns text language plpgsql immutable as $$
declare
  clean text := lower(regexp_replace(coalesce(p_value,''),'\s+','','g'));
  term text; sign_value numeric; coefficient numeric; p_total numeric := 0; q_total numeric := 0; constant_total numeric := 0;
begin
  clean := replace(replace(clean,'×','*'),'·','*');
  clean := replace(clean,'2(p+2q)','2p+4q');
  clean := replace(clean,'2(2q+p)','4q+2p');
  clean := replace(clean,'(', ''); clean := replace(clean,')',''); clean := replace(clean,'*','');
  clean := regexp_replace(clean,'-','+-','g');
  for term in select value from regexp_split_to_table(clean,'\+') value where value <> '' loop
    sign_value := case when left(term,1)='-' then -1 else 1 end;
    term := ltrim(term,'-');
    if term ~ '^[0-9.]*p$' then coefficient := coalesce(nullif(regexp_replace(term,'p$',''),''),'1')::numeric; p_total := p_total + sign_value*coefficient;
    elsif term ~ '^[0-9.]*q$' then coefficient := coalesce(nullif(regexp_replace(term,'q$',''),''),'1')::numeric; q_total := q_total + sign_value*coefficient;
    elsif term ~ '^[0-9.]+$' then constant_total := constant_total + sign_value*term::numeric;
    else return null; end if;
  end loop;
  return constant_total::text||'|'||p_total::text||'|'||q_total::text;
end;
$$;

create or replace function public.math_part_scores(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable as $$
declare
  part_key jsonb; part_id text; mode text; possible numeric; raw_json jsonb; raw_text text; raw_norm text; expected_norm text; raw_number double precision; is_part_correct boolean; items jsonb := '[]'::jsonb;
begin
  for part_key in select value from jsonb_array_elements(coalesce(p_answer_key->'parts','[]'::jsonb)) loop
    part_id := part_key->>'id'; mode := coalesce(part_key->>'normalizer','text'); possible := coalesce((part_key->>'points')::numeric,0);
    is_part_correct := false; raw_text := ''; raw_norm := '';
    if mode in ('set','contains') and not (part_key ? 'numericRange') then
      raw_json := coalesce(p_answers->p_question_id->part_id,'[]'::jsonb); if jsonb_typeof(raw_json)<>'array' then raw_json := '[]'::jsonb; end if;
      select coalesce(string_agg(normalize_math_answer(value,'text'),',' order by normalize_math_answer(value,'text')),'') into raw_norm from jsonb_array_elements_text(raw_json) response(value);
      select coalesce(string_agg(normalize_math_answer(value,'text'),',' order by normalize_math_answer(value,'text')),'') into expected_norm from jsonb_array_elements_text(coalesce(part_key->'accepted','[]'::jsonb)) accepted(value);
      select coalesce(string_agg(value,', ' order by value),'') into raw_text from jsonb_array_elements_text(raw_json) response(value);
      if mode='contains' then
        is_part_correct := exists(select 1 from jsonb_array_elements_text(raw_json) response(value) cross join jsonb_array_elements_text(coalesce(part_key->'accepted','[]'::jsonb)) accepted(value) where normalize_math_answer(response.value,'text')=normalize_math_answer(accepted.value,'text'));
      else is_part_correct := raw_norm<>'' and raw_norm=expected_norm; end if;
    else
      raw_text := case when part_id='answer' and jsonb_typeof(p_answers->p_question_id)='string' then coalesce(p_answers->>p_question_id,'') else coalesce(p_answers->p_question_id->>part_id,'') end;
      if part_key ? 'numericRange' then
        raw_json := case when part_id='answer' and jsonb_typeof(p_answers->p_question_id)='string' then p_answers->p_question_id else p_answers->p_question_id->part_id end;
        raw_text := case when jsonb_typeof(raw_json)='string' then raw_json #>> '{}' else '' end;
        -- Match JavaScript trim and decimal parsing without accepting units or exponents.
        raw_norm := btrim(raw_text, U&'\0009\000A\000B\000C\000D\0020\00A0\1680\2000\2001\2002\2003\2004\2005\2006\2007\2008\2009\200A\2028\2029\202F\205F\3000\FEFF');
        if raw_norm ~ '^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$'
          and jsonb_typeof(part_key->'numericRange'->'min')='number'
          and jsonb_typeof(part_key->'numericRange'->'max')='number' then
          begin
            raw_number := raw_norm::double precision;
            is_part_correct := raw_number::text not in ('Infinity','-Infinity','NaN')
              and raw_number >= (part_key->'numericRange'->>'min')::double precision
              and raw_number <= (part_key->'numericRange'->>'max')::double precision;
          exception when numeric_value_out_of_range or invalid_text_representation then
            is_part_correct := false;
          end;
        end if;
      elsif mode='keywords' then
        raw_norm := normalize_math_answer(raw_text,'text');
        is_part_correct := raw_norm<>'' and exists(select 1 from jsonb_array_elements(coalesce(part_key->'keywords','[]'::jsonb)) groups(value) where not exists(select 1 from jsonb_array_elements_text(groups.value) words(word) where position(normalize_math_answer(words.word,'text') in raw_norm)=0));
      elsif mode='arrowDown' then is_part_correct := normalize_math_answer(raw_text,'text')='down';
      elsif mode='linearExpression' then
        is_part_correct := spip_linear_signature(raw_text) is not null and exists(select 1 from jsonb_array_elements_text(coalesce(part_key->'accepted','[]'::jsonb)) accepted(value) where spip_linear_signature(accepted.value)=spip_linear_signature(raw_text));
      else
        raw_norm := normalize_math_answer(raw_text,mode);
        is_part_correct := raw_norm<>'' and exists(select 1 from jsonb_array_elements_text(coalesce(part_key->'accepted','[]'::jsonb)) accepted(value) where normalize_math_answer(accepted.value,mode)=raw_norm);
      end if;
    end if;
    items := items || jsonb_build_array(jsonb_build_object('id',part_id,'response',raw_text,'score',case when is_part_correct then possible else 0 end,'possible',possible,'correct',is_part_correct,'normalizer',mode,'reviewRecommended',coalesce((part_key->>'reviewRecommended')::boolean,mode in ('keywords','arrowDown'))));
  end loop;
  return jsonb_build_object('parts',items);
end;
$$;

create or replace function public.spip_sequence_group_matches(p_response jsonb, p_group jsonb)
returns boolean language plpgsql immutable as $$
declare
  responses text[];
  expected text[];
  start_index integer;
  offset_index integer;
  matched boolean;
begin
  select array_agg(normalize_math_answer(coalesce(p_response->>ids.value, ''), 'text') order by ids.ordinality)
  into responses
  from jsonb_array_elements_text(coalesce(p_group->'partIds', '[]'::jsonb)) with ordinality ids(value, ordinality);

  select array_agg(normalize_math_answer(values.value, 'text') order by values.ordinality)
  into expected
  from jsonb_array_elements_text(coalesce(p_group->'acceptedSequence', '[]'::jsonb)) with ordinality values(value, ordinality);

  if coalesce(array_length(expected, 1), 0) = 0
    or coalesce(array_length(responses, 1), 0) < array_length(expected, 1) then
    return false;
  end if;

  for start_index in 1..(array_length(responses, 1) - array_length(expected, 1) + 1) loop
    matched := true;
    for offset_index in 1..array_length(expected, 1) loop
      if responses[start_index + offset_index - 1] <> expected[offset_index] then
        matched := false;
        exit;
      end if;
    end loop;
    if matched then return true; end if;
  end loop;
  return false;
end;
$$;

create or replace function public.answer_response(p_answer_key jsonb, p_answers jsonb)
returns text language plpgsql stable as $$
declare source_name text := p_answer_key->>'source';
begin
  if source_name='questionMap' then return coalesce(p_answers->>(p_answer_key->>'id'),'');
  elsif source_name in ('aiGrade','aiSplitGrade') then return coalesce(p_answers->>(p_answer_key->>'id'),'');
  elsif source_name in ('mathMultiPart','rayDiagram','diagramAnnotation','geometryConstruction','biologicalDrawing','practicalGraph','virtualMeasurement','dependent') then return coalesce((p_answers->(p_answer_key->>'id'))::text,'');
  elsif source_name='connections' then return coalesce(p_answers->'connections'->>(p_answer_key->>'object'),'');
  elsif source_name='textAnswers' then return coalesce(p_answers->'textAnswers'->>(p_answer_key->>'id'),'');
  elsif source_name='choices' then return coalesce(p_answers->'choices'->>(p_answer_key->>'id'),'');
  elsif source_name='colours' then return coalesce(p_answers->'colours'->>(p_answer_key->>'region'),'');
  elsif source_name='rwAnswers' then return coalesce(p_answers->'rwAnswers'->>(p_answer_key->>'id'),''); end if;
  return '';
end;
$$;

create or replace function public.answer_score(p_question_id text, p_answer_key jsonb, p_response text, p_answers jsonb default '{}'::jsonb)
returns numeric language plpgsql stable as $$
declare
  source_name text := p_answer_key->>'source'; possible numeric := question_points(p_answer_key); raw_score numeric := 0; details jsonb; correct_count integer := 0; category_count integer := 0;
begin
  if source_name='questionMap' then return case when normalize_answer(p_response) in (select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') accepted(value)) then possible else 0 end;
  elsif source_name in ('aiGrade','aiSplitGrade') then return least(greatest(coalesce((p_answers->'aiGrades'->p_question_id->>'score')::numeric,0),0),possible);
  elsif source_name='mathMultiPart' then
    details := math_part_scores(p_question_id,p_answer_key,p_answers);
    if p_answer_key->>'scoringStrategy'='investigationPlan' then
      select count(distinct key_part.value->>'category'),count(*) into category_count,correct_count from jsonb_array_elements(p_answer_key->'parts') with ordinality key_part(value,ordinality) join jsonb_array_elements(details->'parts') with ordinality scored(value,ordinality) using(ordinality) where coalesce((scored.value->>'correct')::boolean,false);
      return least(case when category_count<5 then category_count else 5+least(2,greatest(0,correct_count-5)) end,possible);
    elsif p_answer_key->>'scoringStrategy'='highestCorrect' then
      select coalesce(max((value->>'possible')::numeric),0) into raw_score from jsonb_array_elements(details->'parts') parts(value) where coalesce((value->>'correct')::boolean,false); return least(raw_score,possible);
    elsif p_answer_key ? 'scoreThresholds' then
      select count(*) into correct_count from jsonb_array_elements(details->'parts') parts(value) where coalesce((value->>'correct')::boolean,false);
      select coalesce(max((value->>'points')::numeric),0) into raw_score from jsonb_array_elements(p_answer_key->'scoreThresholds') thresholds(value) where correct_count>=coalesce((value->>'minCorrect')::integer,0); return least(raw_score,possible);
    end if;
  elsif source_name='geometryConstruction' then details := spip_y8_math_geometry_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='rayDiagram' then details := ray_diagram_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='diagramAnnotation' then details := case when p_answer_key->>'variant'='doubleArrow' then p6_double_arrow_details(p_question_id,p_answer_key,p_answers) else diagram_annotation_details(p_question_id,p_answer_key,p_answers) end;
  elsif source_name='biologicalDrawing' then details := p6_biological_drawing_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='practicalGraph' then details := p6_practical_graph_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='virtualMeasurement' then details := p6_virtual_measurement_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='dependent' then details := spip_y8_math_dependent_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='connections' then return case when p_response=p_answer_key->>'target' then possible else 0 end;
  elsif source_name in ('textAnswers','rwAnswers') then return case when normalize_answer(p_response) in (select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') accepted(value)) then possible else 0 end;
  elsif source_name='choices' then return case when p_response=p_answer_key->>'correct' then possible else 0 end;
  elsif source_name='colours' then return case when lower(p_response)=lower(p_answer_key->>'colour') then possible else 0 end;
  else return 0; end if;
  select coalesce(sum((value->>'score')::numeric),0) into raw_score from jsonb_array_elements(coalesce(details->'parts','[]'::jsonb)) parts(value);
  return least(greatest(raw_score,0),possible);
end;
$$;

create or replace function public.grading_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable as $$
begin
  if p_answer_key->>'source' in ('aiGrade','aiSplitGrade') then return coalesce(p_answers->'aiGrades'->p_question_id,'{}'::jsonb);
  elsif p_answer_key->>'source'='mathMultiPart' then return math_part_scores(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='geometryConstruction' then return spip_y8_math_geometry_details(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='rayDiagram' then return ray_diagram_details(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='diagramAnnotation' then return case when p_answer_key->>'variant'='doubleArrow' then p6_double_arrow_details(p_question_id,p_answer_key,p_answers) else diagram_annotation_details(p_question_id,p_answer_key,p_answers) end;
  elsif p_answer_key->>'source'='biologicalDrawing' then return p6_biological_drawing_details(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='practicalGraph' then return p6_practical_graph_details(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='virtualMeasurement' then return p6_virtual_measurement_details(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='dependent' then return spip_y8_math_dependent_details(p_question_id,p_answer_key,p_answers); end if;
  return '{}'::jsonb;
end;
$$;

create or replace function public.response_display(p_question_id text, p_answer_key jsonb, p_response text)
returns text language plpgsql stable as $$
declare response_json jsonb; part_key jsonb; part_id text; raw_json jsonb; raw_text text; items text[] := array[]::text[];
begin
  if p_response is null or p_response='' then return 'No answer'; end if;
  if p_answer_key->>'source' in ('mathMultiPart','dependent') then
    response_json := p_response::jsonb; if response_json='{}'::jsonb then return 'No answer'; end if; if jsonb_typeof(response_json)='string' then return coalesce(response_json #>> '{}','No answer'); end if;
    for part_key in select value from jsonb_array_elements(coalesce(p_answer_key->'parts','[]'::jsonb)) loop
      part_id := part_key->>'id'; raw_json := response_json->part_id;
      if raw_json is null then raw_text := ''; elsif jsonb_typeof(raw_json)='array' then select coalesce(string_agg(value,', '),'') into raw_text from jsonb_array_elements_text(raw_json) response(value); else raw_text := response_json->>part_id; end if;
      if coalesce(raw_text,'')<>'' then items := array_append(items,part_id||': '||raw_text); end if;
    end loop;
    if array_length(items,1) is null then select coalesce(string_agg(key||': '||(value #>> '{}'),'; '),'No answer') into raw_text from jsonb_each(response_json); return raw_text; end if;
    return array_to_string(items,'; ');
  elsif p_answer_key->>'source' in ('rayDiagram','diagramAnnotation','geometryConstruction','biologicalDrawing','practicalGraph','virtualMeasurement') then
    response_json := p_response::jsonb; if response_json='{}'::jsonb then return 'No answer'; end if;
    return case p_answer_key->>'source' when 'biologicalDrawing' then 'Biological drawing recorded' when 'practicalGraph' then 'Graph response recorded' when 'virtualMeasurement' then 'Virtual measurements recorded' when 'geometryConstruction' then 'Geometry construction recorded' else initcap(coalesce(p_answer_key->>'variant','diagram'))||' annotation recorded' end;
  elsif p_answer_key->>'source'='choices' then return upper(p_response); end if;
  return p_response;
end;
$$;

create or replace function get_staff_profile()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'id', s.id,
    'email', s.email,
    'display_name', s.display_name,
    'firstName', coalesce(s.first_name, ''),
    'lastName', coalesce(s.last_name, ''),
    'dateOfBirth', coalesce(s.date_of_birth::text, ''),
    'gender', coalesce(s.gender, ''),
    'tel', coalesce(s.tel, ''),
    'role', s.role,
    'isSuperAdmin', s.role = 'super_admin',
    'permissions', coalesce((
      select jsonb_agg(p.feature_key order by p.feature_key)
      from staff_permissions p
      where p.staff_id = s.id
    ), '[]'::jsonb)
  )
  from staff_users s
  where s.id = auth.uid()
    and s.deleted_at is null;
$$;

create or replace function update_own_staff_profile(p_first_name text, p_last_name text, p_date_of_birth date, p_gender text, p_tel text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  clean_first_name text := trim(coalesce(p_first_name, ''));
  clean_last_name text := trim(coalesce(p_last_name, ''));
  clean_gender text := nullif(lower(trim(coalesce(p_gender, ''))), '');
  clean_tel text := nullif(trim(coalesce(p_tel, '')), '');
begin
  if not is_staff() then
    raise exception 'Not authorized';
  end if;

  if clean_first_name = '' then
    raise exception 'First name is required';
  end if;

  if clean_last_name = '' then
    raise exception 'Last name is required';
  end if;

  if p_date_of_birth is null then
    raise exception 'Date of birth is required';
  end if;

  if clean_gender is not null and clean_gender not in ('female', 'male', 'other', 'prefer_not_to_say') then
    raise exception 'Invalid gender';
  end if;

  update staff_users
  set first_name = clean_first_name,
      last_name = clean_last_name,
      date_of_birth = p_date_of_birth,
      gender = clean_gender,
      tel = clean_tel,
      display_name = concat_ws(' ', clean_first_name, clean_last_name)
  where id = auth.uid()
    and deleted_at is null;

  return (
    select jsonb_build_object(
      'id', s.id,
      'email', s.email,
      'display_name', s.display_name,
      'firstName', coalesce(s.first_name, ''),
      'lastName', coalesce(s.last_name, ''),
      'dateOfBirth', coalesce(s.date_of_birth::text, ''),
      'gender', coalesce(s.gender, ''),
      'tel', coalesce(s.tel, ''),
      'role', s.role,
      'isSuperAdmin', s.role = 'super_admin',
      'permissions', coalesce((
        select jsonb_agg(p.feature_key order by p.feature_key)
        from staff_permissions p
        where p.staff_id = s.id
      ), '[]'::jsonb)
    )
    from staff_users s
    where s.id = auth.uid()
      and s.deleted_at is null
  );
end;
$$;

create or replace function list_staff_users()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not is_super_admin() then
    raise exception 'Not authorized';
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', s.id,
      'email', s.email,
      'display_name', s.display_name,
      'role', s.role,
      'isSuperAdmin', s.role = 'super_admin',
      'created_at', s.created_at,
      'permissions', coalesce((
        select jsonb_agg(p.feature_key order by p.feature_key)
        from staff_permissions p
        where p.staff_id = s.id
      ), '[]'::jsonb)
    ) order by s.created_at desc)
    from staff_users s
    where s.deleted_at is null
  ), '[]'::jsonb);
end;
$$;

drop function if exists update_staff_access(uuid, text, text[], text);

create or replace function update_staff_access(p_staff_id uuid, p_role text, p_permissions text[])
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  clean_role text := lower(trim(coalesce(p_role, 'staff')));
  clean_permissions text[];
  super_admin_count int;
begin
  if not is_super_admin() then
    raise exception 'Not authorized';
  end if;

  if clean_role = 'admin' then
    clean_role := 'super_admin';
  end if;

  if clean_role not in ('staff', 'super_admin') then
    raise exception 'Invalid role';
  end if;

  if not exists (select 1 from staff_users where id = p_staff_id and deleted_at is null) then
    raise exception 'Staff user not found';
  end if;

  select count(*) into super_admin_count
  from staff_users
  where role = 'super_admin'
    and deleted_at is null
    and id <> p_staff_id;

  if p_staff_id = auth.uid() and clean_role <> 'super_admin' and super_admin_count = 0 then
    raise exception 'Cannot remove the last Super Admin';
  end if;

  clean_permissions := array(
    select distinct permission
    from unnest(coalesce(p_permissions, array[]::text[])) permission
    where permission in (
      'dashboard',
      'test_catalog',
      'generate_links',
      'view_results',
      'view_reports',
      'hours_cross_check',
      'staff_management'
    )
    order by permission
  );

  update staff_users
  set role = clean_role
  where id = p_staff_id;

  delete from staff_permissions
  where staff_id = p_staff_id;

  if clean_role = 'staff' then
    insert into staff_permissions (staff_id, feature_key, granted_by)
    select p_staff_id, permission, auth.uid()
    from unnest(clean_permissions) permission
    on conflict (staff_id, feature_key) do update set
      granted_by = excluded.granted_by,
      granted_at = now();
  end if;

  return (
    select jsonb_build_object(
      'id', s.id,
      'email', s.email,
      'display_name', s.display_name,
      'role', s.role,
      'isSuperAdmin', s.role = 'super_admin',
      'permissions', coalesce((
        select jsonb_agg(p.feature_key order by p.feature_key)
        from staff_permissions p
        where p.staff_id = s.id
      ), '[]'::jsonb)
    )
    from staff_users s
    where s.id = p_staff_id
      and s.deleted_at is null
  );
end;
$$;

drop function if exists create_test_assignment(text);

create or replace function create_test_assignment(p_test_id text, p_branch text)
returns table(id uuid, test_id text, assignment_token text, branch text, created_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
declare
  clean_branch text := lower(trim(coalesce(p_branch, '')));
begin
  perform require_staff_permission('generate_links');

  if clean_branch not in ('ram', 'ekamai') then
    raise exception 'Choose Ram or Ekamai before generating a test link.';
  end if;

  if not exists (select 1 from tests where tests.id = p_test_id and tests.status = 'active') then
    raise exception 'Cannot create assignment for inactive or missing test %', p_test_id;
  end if;
  return query
    insert into test_assignments (test_id, branch, created_by)
    values (p_test_id, clean_branch, auth.uid())
    returning test_assignments.id, test_assignments.test_id, test_assignments.assignment_token, test_assignments.branch, test_assignments.created_at;
end;
$$;

create or replace function get_assignment(p_token text)
returns table(assignment_id uuid, assignment_token text, test_id text, title text, subject text, level text, status text, branch text)
language sql
stable
security definer
set search_path = public
as $$
  select a.id, a.assignment_token, t.id, t.title, t.subject, t.level, a.status, coalesce(a.branch, '')
  from test_assignments a
  join tests t on t.id = a.test_id
  where a.assignment_token = p_token and a.status = 'active' and t.status = 'active'
  limit 1;
$$;

create or replace function submit_attempt(p_assignment_token text, p_student jsonb, p_answers jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  assignment_row test_assignments%rowtype;
  v_student_id uuid;
  v_attempt_id uuid;
  v_possible numeric;
  v_total numeric;
  sections jsonb;
begin
  select * into assignment_row
  from test_assignments
  where assignment_token = p_assignment_token
  for update;

  if assignment_row.id is null then
    raise exception 'Invalid or inactive assignment';
  end if;

  if assignment_row.status <> 'active'
    or exists (select 1 from test_attempts where assignment_id = assignment_row.id) then
    raise exception 'This test link has already been used.';
  end if;

  if assignment_row.branch is null or assignment_row.branch not in ('ram', 'ekamai') then
    raise exception 'This test link does not have a valid branch. Ask staff for a new link.';
  end if;

  insert into students (full_name, nickname, date_of_birth)
  values (
    nullif(trim(p_student->>'fullName'), ''),
    nullif(trim(p_student->>'nickname'), ''),
    (p_student->>'dateOfBirth')::date
  )
  returning id into v_student_id;

  with scored as (
    select
      q.*,
      q.answer_key || jsonb_build_object('id', q.id, 'points', q.points) as answer_key_with_meta,
      answer_response(q.answer_key || jsonb_build_object('id', q.id, 'points', q.points), p_answers) as response_value
    from test_questions q
    where q.test_id = assignment_row.test_id
  ),
  scored_display as (
    select
      *,
      answer_score(id, answer_key_with_meta, response_value, p_answers) as awarded,
      question_points(answer_key_with_meta) as possible,
      is_correct_answer(id, answer_key_with_meta, response_value, p_answers) as correct,
      response_display(id, answer_key, response_value) as response_text
    from scored
  )
  select coalesce(sum(possible), 0), coalesce(sum(awarded), 0)
  into v_possible, v_total
  from scored_display;

  insert into test_attempts (assignment_id, student_id, test_id, test_date, score_total, score_possible, score_percent)
  values (
    assignment_row.id,
    v_student_id,
    assignment_row.test_id,
    coalesce((p_student->>'testDate')::date, current_date),
    v_total,
    v_possible,
    case when v_possible = 0 then 0 else round((v_total::numeric / v_possible::numeric) * 100)::int end
  )
  returning id into v_attempt_id;

  insert into attempt_answers (attempt_id, question_id, part, prompt, response, correct_answer, is_correct, awarded_points, possible_points, grading_details, transcript_ref, position)
  select
    v_attempt_id,
    id,
    part,
    prompt,
    response_text,
    answer_key->>'display',
    correct,
    awarded,
    possible,
    details,
    transcript_ref,
    position
  from (
    select
      q.*,
      q.answer_key || jsonb_build_object('id', q.id, 'points', q.points) as answer_key_with_meta,
      answer_response(q.answer_key || jsonb_build_object('id', q.id, 'points', q.points), p_answers) as response_value,
      answer_score(q.id, q.answer_key || jsonb_build_object('id', q.id, 'points', q.points), answer_response(q.answer_key || jsonb_build_object('id', q.id, 'points', q.points), p_answers), p_answers) as awarded,
      question_points(q.answer_key || jsonb_build_object('id', q.id, 'points', q.points)) as possible,
      is_correct_answer(q.id, q.answer_key || jsonb_build_object('id', q.id, 'points', q.points), answer_response(q.answer_key || jsonb_build_object('id', q.id, 'points', q.points), p_answers), p_answers) as correct,
      grading_details(q.id, q.answer_key || jsonb_build_object('id', q.id, 'points', q.points), p_answers) as details,
      response_display(q.id, q.answer_key, answer_response(q.answer_key || jsonb_build_object('id', q.id, 'points', q.points), p_answers)) as response_text
    from test_questions q
    where q.test_id = assignment_row.test_id
  ) scored_rows;

  select jsonb_object_agg(part_key, part_items)
  into sections
  from (
    select
      lower(replace(part, ' ', '')) as part_key,
      jsonb_agg(jsonb_build_object(
        'part', part,
        'prompt', prompt,
        'response', response,
        'correctAnswer', correct_answer,
        'correct', is_correct,
        'score', awarded_points,
        'possible', possible_points,
        'gradingDetails', grading_details,
        'transcript', transcript_ref
      ) order by position) as part_items
    from attempt_answers
    where attempt_answers.attempt_id = v_attempt_id
    group by part
  ) grouped;

  update test_assignments
  set status = 'closed'
  where id = assignment_row.id;

  return jsonb_build_object(
    'attemptId', v_attempt_id,
    'total', v_total,
    'possible', v_possible,
    'sections', coalesce(sections, '{}'::jsonb)
  );
end;
$$;

create or replace view admin_attempt_results as
select
  a.id as attempt_id,
  a.test_id,
  coalesce(ta.branch, '') as branch,
  ta.created_by,
  creator.email as created_by_email,
  creator.display_name as created_by_name,
  t.title as test_title,
  t.subject,
  t.level,
  s.full_name,
  s.nickname,
  s.date_of_birth,
  a.test_date,
  a.score_total,
  a.score_possible,
  a.score_percent,
  a.submitted_at,
  (
    select jsonb_agg(jsonb_build_object('part', part, 'total', awarded_total, 'possible', possible_total) order by part)
    from (
      select part, sum(awarded_points) as awarded_total, sum(possible_points) as possible_total
      from attempt_answers
      where attempt_id = a.id
      group by part
    ) part_scores
  ) as part_scores,
  (
    select jsonb_agg(jsonb_build_object(
      'questionId', question_id,
      'part', part,
      'prompt', prompt,
      'response', response,
      'correctAnswer', correct_answer,
      'correct', is_correct,
      'score', awarded_points,
      'possible', possible_points,
      'gradingDetails', grading_details,
      'transcript', transcript_ref
    ) order by position)
    from attempt_answers
    where attempt_id = a.id
  ) as answers
from test_attempts a
join test_assignments ta on ta.id = a.assignment_id
join tests t on t.id = a.test_id
join students s on s.id = a.student_id
left join staff_users creator on creator.id = ta.created_by
where has_staff_permission('view_results') or has_staff_permission('view_reports');

create or replace function list_admin_results()
returns setof admin_attempt_results
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform require_staff_permission('view_results');
  return query
    select *
    from admin_attempt_results
    order by submitted_at desc;
end;
$$;

create or replace function get_admin_result(p_attempt_id uuid)
returns setof admin_attempt_results
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  perform require_staff_permission('view_reports');
  return query
    select *
    from admin_attempt_results
    where attempt_id = p_attempt_id;
end;
$$;

grant usage on schema public to anon, authenticated;
grant execute on function get_assignment(text) to anon, authenticated;
grant execute on function submit_attempt(text, jsonb, jsonb) to anon, authenticated;
grant execute on function create_test_assignment(text, text) to authenticated;
grant execute on function get_staff_profile() to authenticated;
grant execute on function update_own_staff_profile(text, text, date, text, text) to authenticated;
grant execute on function list_staff_users() to authenticated;
grant execute on function update_staff_access(uuid, text, text[]) to authenticated;
grant execute on function list_admin_results() to authenticated;
grant execute on function get_admin_result(uuid) to authenticated;
grant select on tests to authenticated;
grant select on admin_attempt_results to authenticated;

update test_assignments assignment
set status = 'closed'
where assignment.status = 'active'
  and (
    assignment.branch is null
    or assignment.branch not in ('ram', 'ekamai')
    or exists (
      select 1
      from test_attempts attempt
      where attempt.assignment_id = assignment.id
    )
  );

alter table staff_users
  drop constraint if exists staff_users_branch_check;

alter table staff_users
  drop column if exists branch;

-- CIE IGCSE Combined Science Paper 4 Extended
insert into public.tests (id, title, subject, level, status, total_points, app_path)
values ('cie-igcse-combined-science-paper-4-extended', 'CIE IGCSE Combined Science Paper 4 Extended', 'Combined Science', 'Extended', 'active', 80, '/tests/cie-igcse-combined-science-paper-4-extended/start')
on conflict (id) do update set
  title = excluded.title,
  subject = excluded.subject,
  level = excluded.level,
  status = excluded.status,
  total_points = excluded.total_points,
  app_path = excluded.app_path;

insert into public.test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
  ('cie-igcse-cs-p4-q1a', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(a) Explain why washing hands before handling food is important for controlling the spread of disease.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q1a","points":2,"display":"Pathogens spread disease; washing removes them and prevents their spread to food.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["pathogen","disease"],["microorganism","disease"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["remove","pathogen"],["stop","spread"],["prevent","food","pathogen"],["hygiene"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 1),
  ('cie-igcse-cs-p4-q1bi', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(b)(i) Describe two differences between the antibody response after the initial vaccination and after the booster vaccination.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q1bi","points":2,"display":"The initial response is slower and produces fewer antibodies; antibody levels also fall faster and lower.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["initial","fewer","antibod"],["booster","more","antibod"],["initial","lower","peak"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["initial","slower"],["booster","faster"],["initial","decrease","faster"],["initial","lower","after"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 2),
  ('cie-igcse-cs-p4-q1bii', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(b)(ii) Select the term that describes the response shown.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q1bii","points":1,"display":"active immunity","status":"official","parts":[{"id":"answer","accepted":["active immunity"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 3),
  ('cie-igcse-cs-p4-q1c', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(c) Explain how platelets in the blood help defend the body against disease.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q1c","points":2,"display":"Platelets form a clot that seals the wound and prevents pathogen entry.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["platelet","clot"],["form","clot"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["clot","seal"],["prevent","pathogen","entry"],["stop","pathogen","enter"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 4),
  ('cie-igcse-cs-p4-q1di', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(d)(i) State the name of the arteries in the heart that may become blocked in heart disease.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q1di","points":1,"display":"coronary / coronary artery / coronary arteries","status":"official","parts":[{"id":"answer","accepted":["coronary","coronary artery","coronary arteries"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 5),
  ('cie-igcse-cs-p4-q1dii', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(d)(ii) State the name of the blood component that transports oxygen.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q1dii","points":1,"display":"red blood cells","status":"official","parts":[{"id":"answer","accepted":["red blood cell","red blood cells","erythrocyte","erythrocytes"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 6),
  ('cie-igcse-cs-p4-q2ai', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(a)(i) Select the two substances transported by cells Q.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q2ai","points":1,"display":"amino acids; sucrose","status":"official","parts":[{"id":"selected","accepted":["amino acids","sucrose"],"points":1,"normalizer":"set"}]}'::jsonb, null, 1, 7),
  ('cie-igcse-cs-p4-q2aii', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(a)(ii) State one function of xylem other than transport.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q2aii","points":1,"display":"support","status":"official","parts":[{"id":"answer","accepted":["support","supporting the plant","structural support"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 8),
  ('cie-igcse-cs-p4-q2b', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(b) State the balanced symbol equation for photosynthesis.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q2b","points":2,"display":"6CO₂ + 6H₂O → C₆H₁₂O₆ + 6O₂","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["6co2","6h2o"],["6 co2","6 h2o"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["c6h12o6","6o2"],["c6h12o6","6 o2"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 9),
  ('cie-igcse-cs-p4-q2c', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(c) Explain the results for test-tube A and test-tube C. Use the words respiration and photosynthesis.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q2c","points":4,"display":"A: respiration releases CO₂ and darkness prevents photosynthesis. C: photosynthesis uses CO₂ faster than respiration releases it.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["a","carbon dioxide","respiration"],["dark","carbon dioxide","respiration"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["a","no","photosynthesis"],["dark","no","photosynthesis"],["photosynthesis","light"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["c","carbon dioxide","photosynthesis"],["purple","carbon dioxide","photosynthesis"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["photosynthesis","higher","respiration"],["photosynthesis","greater","respiration"],["photosynthesis","faster","respiration"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 4, 10),
  ('cie-igcse-cs-p4-q2d', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(d) Explain the effect of deforestation on biodiversity.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q2d","points":2,"display":"It removes habitats and food, so some species may become extinct.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["less","food"],["fewer","food"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["species","extinct"],["remove","habitat"],["loss","habitat"],["remove","shelter"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 11),
  ('cie-igcse-cs-p4-q3ai', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(a)(i) State the function of part X in the digestive system.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q3ai","points":1,"display":"egestion","status":"official","parts":[{"id":"answer","accepted":["egestion","egest faeces","egest feces"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 12),
  ('cie-igcse-cs-p4-q3aii', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(a)(ii) Complete the sentences about part Y and digestion of fats and oils.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q3aii","points":3,"display":"pancreas; lipase; fatty acids and glycerol","status":"official","parts":[{"id":"organ","accepted":["pancreas"],"points":1,"normalizer":"text"},{"id":"enzyme","accepted":["lipase"],"points":1,"normalizer":"text"},{"id":"products","accepted":["fatty acids and glycerol","glycerol and fatty acids","fatty acid and glycerol"],"points":1,"normalizer":"text"}]}'::jsonb, null, 3, 13),
  ('cie-igcse-cs-p4-q3bi', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(b)(i) The enzyme shown is active in the mouth. Explain why its activity changes when it reaches the stomach.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q3bi","points":3,"display":"The stomach''s lower pH changes the active-site shape, so the substrate no longer fits.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["stomach","acid"],["stomach","lower","ph"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["active site","change","shape"],["enzyme","denature"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["substrate","no longer","fit"],["not","complementary"],["enzyme substrate","no longer","form"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 3, 14),
  ('cie-igcse-cs-p4-q3bii', 'cie-igcse-combined-science-paper-4-extended', 'Biology 1–3', '(b)(ii) Draw a curve on Fig. 3.2 to show the activity of a protease enzyme found in the stomach.', '{"source":"diagramAnnotation","id":"cie-igcse-cs-p4-q3bii","points":1,"display":"(b)(ii) Draw a curve on Fig. 3.2 to show the activity of a protease enzyme found in the stomach.","status":"official","variant":"curve","geometry":{"variant":"curve","plot":{"minX":0.16,"maxX":0.92,"minY":0.06,"maxY":0.87},"optimum":{"minX":0.235,"maxX":0.39},"baselineTolerance":0.18}}'::jsonb, null, 1, 15),
  ('cie-igcse-cs-p4-q4ai', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(a)(i) Define activation energy.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q4ai","points":1,"display":"the minimum energy that colliding particles must have to react","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["minimum","energy","colliding","particles","react"],["minimum","energy","collision","reaction"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 16),
  ('cie-igcse-cs-p4-q4aii', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(a)(ii) Draw and label an arrow to show the activation energy for reaction 2.', '{"source":"diagramAnnotation","id":"cie-igcse-cs-p4-q4aii","points":1,"display":"(a)(ii) Draw and label an arrow to show the activation energy for reaction 2.","status":"official","variant":"arrow","geometry":{"variant":"arrow","start":{"x":0.775,"y":0.54},"peak":{"x":0.775,"y":0.06},"endpointTolerance":0.1,"labelTolerance":0.15}}'::jsonb, null, 1, 17),
  ('cie-igcse-cs-p4-q4b', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(b) State how the temperature changes during reaction 2 and give a reason.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q4b","points":1,"display":"The temperature decreases because the reaction is endothermic and takes in thermal energy.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["temperature","decrease","endothermic"],["temperature","decrease","takes in","thermal"],["temperature","decrease","products","more","energy"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 18),
  ('cie-igcse-cs-p4-q4ci', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(c)(i) Calcium carbonate reacts with dilute hydrochloric acid to produce calcium chloride. Select the other two products.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q4ci","points":2,"display":"carbon dioxide and water","status":"official","parts":[{"id":"selected","accepted":["carbon dioxide","water"],"points":2,"normalizer":"set"}]}'::jsonb, null, 2, 19),
  ('cie-igcse-cs-p4-q4cii', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(c)(ii) Explain, using particle collisions and energy, why increasing the temperature increases the rate of reaction.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q4cii","points":2,"display":"Collisions occur more frequently and more particles have energy above the activation energy.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["collision","more","frequent"],["collision","frequency","increase"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["more","particles","activation","energy"],["more","successful","collision"],["more","energetic","collision"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 20),
  ('cie-igcse-cs-p4-q5ai', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(a)(i) Use Table 5.1 to state why aluminium and copper are used in electrical cables.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q5ai","points":1,"display":"high electrical conductivity","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["high","electrical","conductivity"],["good","conductor"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 21),
  ('cie-igcse-cs-p4-q5aii', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(a)(ii) Use Table 5.1 to state why aluminium is used in overhead electrical cables.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q5aii","points":1,"display":"Aluminium has a low density and is lightweight.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["aluminium","lower","density"],["aluminium","light"],["low","density"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 22),
  ('cie-igcse-cs-p4-q5aiii', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(a)(iii) Use Table 5.1 to state why copper is not used to make food containers.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q5aiii","points":1,"display":"Some copper compounds are toxic.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["copper","compound","toxic"],["aluminium","not","corrode"],["aluminium","protective","oxide"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 23),
  ('cie-igcse-cs-p4-q5bi', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(b)(i) State what is meant by an alloy.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q5bi","points":1,"display":"a mixture of a metal with one or more other elements","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["mixture","metal","element"],["metal","mixed","other","element"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 24),
  ('cie-igcse-cs-p4-q5bii', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(b)(ii) Explain why steel is stronger than pure iron.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q5bii","points":2,"display":"Different-sized particles prevent the layers from sliding over each other.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["different","size","particles"],["different","size","atoms"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["stop","layers","sliding"],["prevent","layers","slide"],["difficult","layers","slide"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 25),
  ('cie-igcse-cs-p4-q5biii', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(b)(iii) Stainless steel is used to make cutlery because it is strong. State one other reason why it is used for cutlery.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q5biii","points":1,"display":"hard / resistant to rusting / does not corrode","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["hard"],["resistant","rust"],["does not","corrode"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 26),
  ('cie-igcse-cs-p4-q5c', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(c) Select the principal method used to extract each metal from its ore.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q5c","points":2,"display":"aluminium: electrolysis; copper and iron: heating with carbon","status":"official","parts":[{"id":"aluminium","accepted":["electrolysis"],"points":1,"normalizer":"text"},{"id":"copper","accepted":["carbon"],"points":1,"normalizer":"text"},{"id":"iron","accepted":["carbon"],"points":1,"normalizer":"text"}],"scoreThresholds":[{"minCorrect":2,"points":1},{"minCorrect":3,"points":2}]}'::jsonb, null, 2, 27),
  ('cie-igcse-cs-p4-q6a', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(a) Exhaust emissions contain carbon dioxide, carbon monoxide and carbon particulates. Describe how each of these three substances forms in a car engine.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q6a","points":2,"display":"Carbon monoxide and carbon particulates form by incomplete combustion; carbon dioxide forms by complete combustion.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["carbon monoxide","carbon particulate","incomplete combustion"],["carbon monoxide","soot","incomplete combustion"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["carbon dioxide","complete combustion"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 28),
  ('cie-igcse-cs-p4-q6b', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(b) Complete the state symbols in the combustion equations: CO₂(__), CO(__), C(__), C₈H₁₈(__).', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q6b","points":2,"display":"CO₂(g), CO(g), C(s), C₈H₁₈(l)","status":"official","parts":[{"id":"gases","accepted":["g, g","g g","g,g"],"points":1,"normalizer":"text"},{"id":"solidLiquid","accepted":["s, l","s l","s,l"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 29),
  ('cie-igcse-cs-p4-q6ci', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(c)(i) Carbon dioxide contains two double bonds. Explain why carbon dioxide is not an unsaturated molecule.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q6ci","points":1,"display":"The double bonds are not between two carbon atoms.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["double","bond","not","two","carbon"],["double","bond","between","carbon","oxygen"],["only","one","carbon"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 30),
  ('cie-igcse-cs-p4-q6cii', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(c)(ii) Suggest two actions that reduce the effect of carbon dioxide emissions on the environment.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q6cii","points":2,"display":"Reduce deforestation and fossil-fuel use; increase renewable energy.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["reduce","deforestation"],["plant","trees"],["reduce","livestock"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["reduce","fossil","fuel"],["renewable"],["wind"],["solar"],["hydrogen"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 31),
  ('cie-igcse-cs-p4-q6di', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(d)(i) Complete and balance the equation: CO + NO → CO₂ + N₂.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q6di","points":1,"display":"2CO + 2NO → 2CO₂ + N₂","status":"official","parts":[{"id":"answer","accepted":["2co + 2no -> 2co2 + n2","2co+2no->2co2+n2","2CO + 2NO → 2CO2 + N2"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 32),
  ('cie-igcse-cs-p4-q6dii', 'cie-igcse-combined-science-paper-4-extended', 'Chemistry 4–6', '(d)(ii) Explain how removing oxides of nitrogen from exhaust gases reduces harm to the environment.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q6dii","points":2,"display":"Removing oxides of nitrogen reduces acid rain.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["acid","rain"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["nitrogen","oxide","remove"],["no","removed"],["less","nitrogen","oxide"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 33),
  ('cie-igcse-cs-p4-q7ai', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(a)(i) Determine the time taken by the student to reach maximum speed.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q7ai","points":1,"display":"40 s","status":"official","parts":[{"id":"answer","accepted":["40","40 s","40 seconds"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 34),
  ('cie-igcse-cs-p4-q7aii', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(a)(ii) Place X at a point on the graph when the student is decelerating.', '{"source":"diagramAnnotation","id":"cie-igcse-cs-p4-q7aii","points":1,"display":"(a)(ii) Place X at a point on the graph when the student is decelerating.","status":"official","variant":"point","geometry":{"variant":"point","segment":{"start":{"x":0.84,"y":0.11},"end":{"x":0.98,"y":0.77}},"tolerance":0.045}}'::jsonb, null, 1, 35),
  ('cie-igcse-cs-p4-q7aiii', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(a)(iii) Determine the distance the student walks at constant speed.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q7aiii","points":3,"display":"1.5 × 60 = 90 m","status":"official","parts":[{"id":"data","accepted":[],"keywords":[["1.5","60"],["40","100"],["constant","1.5"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"working","accepted":[],"keywords":[["distance","speed","time"],["1.5","60"],["area"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":["90","90 m"],"points":3,"normalizer":"text"}]}'::jsonb, null, 3, 36),
  ('cie-igcse-cs-p4-q7b', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(b) A student of mass 55 kg climbs 0.15 m. Calculate the increase in gravitational potential energy.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q7b","points":3,"display":"55 × 9.8 × 0.15 = 81 J","status":"official","parts":[{"id":"formula","accepted":[],"keywords":[["mgh"],["55","9.8","0.15"],["mass","gravity","height"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":["81","80.9","80.85"],"points":2,"normalizer":"text"},{"id":"unit","accepted":["j","joule","joules"],"points":1,"normalizer":"text"}]}'::jsonb, null, 3, 37),
  ('cie-igcse-cs-p4-q8ai', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(a)(i) State the region of the electromagnetic spectrum with the main effect that warms the Earth.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q8ai","points":1,"display":"infrared","status":"official","parts":[{"id":"answer","accepted":["infrared","infra-red","ir"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 38),
  ('cie-igcse-cs-p4-q8aii', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(a)(ii) Complete the explanation of global warming by selecting the correct term for each blank.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q8aii","points":1,"display":"absorbed; greater than; emitted","status":"official","parts":[{"id":"first","accepted":["absorbed"],"points":1,"normalizer":"text"},{"id":"second","accepted":["greater than"],"points":1,"normalizer":"text"},{"id":"third","accepted":["emitted"],"points":1,"normalizer":"text"}],"scoreThresholds":[{"minCorrect":3,"points":1}]}'::jsonb, null, 1, 39),
  ('cie-igcse-cs-p4-q8bi', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(b)(i) State the type of wave that requires a medium to travel.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q8bi","points":1,"display":"sound","status":"official","parts":[{"id":"answer","accepted":["sound","sound wave","sound waves"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 40),
  ('cie-igcse-cs-p4-q8bii', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(b)(ii) Describe the difference between transverse and longitudinal waves in terms of the direction of vibrations.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q8bii","points":2,"display":"Transverse vibrations are perpendicular to propagation; longitudinal vibrations are parallel.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["transverse","perpendicular"],["transverse","right angle"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":[],"keywords":[["longitudinal","parallel"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 2, 41),
  ('cie-igcse-cs-p4-q8c', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(c) The Earth orbits the Sun at radius 1.51 × 10⁸ km in 365.25 days. Calculate its average speed in km/h.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q8c","points":3,"display":"1.08 × 10⁵ km/h","status":"official","parts":[{"id":"time","accepted":[],"keywords":[["365.25","24"],["8766"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"formula","accepted":[],"keywords":[["2","pi","radius","time"],["circumference","time"],["2πr","t"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":["108000","1.08 x 10^5","1.08 × 10^5","1.08e5"],"points":3,"normalizer":"text"}]}'::jsonb, null, 3, 42),
  ('cie-igcse-cs-p4-q8di', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(d)(i) State the stage after the main-sequence stage in the life cycle of the Sun.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q8di","points":1,"display":"red giant","status":"official","parts":[{"id":"answer","accepted":["red giant"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 43),
  ('cie-igcse-cs-p4-q8dii', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(d)(ii) Explain why the Sun will not become a black hole.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q8dii","points":1,"display":"The Sun does not have enough mass; only very massive stars become black holes.","status":"official","parts":[{"id":"answer","accepted":[],"keywords":[["not","massive","enough"],["small","mass"],["insufficient","mass"],["only","massive","star","black hole"]],"points":1,"normalizer":"keywords","reviewRecommended":false}]}'::jsonb, null, 1, 44),
  ('cie-igcse-cs-p4-q9ai', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(a)(i) Components T and U have resistances 5.4 Ω and 3.5 Ω. Calculate their combined resistance.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q9ai","points":1,"display":"8.9 Ω","status":"official","parts":[{"id":"answer","accepted":["8.9","8.9 ohm","8.9 Ω"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 45),
  ('cie-igcse-cs-p4-q9aii', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(a)(ii) The current in R is 2.7 A and in T is 2.5 A. Determine the current in S and U.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q9aii","points":2,"display":"S = 0.2 A; U = 2.5 A","status":"official","parts":[{"id":"s","accepted":["0.2","0.2 a"],"points":1,"normalizer":"text"},{"id":"u","accepted":["2.5","2.5 a"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 46),
  ('cie-igcse-cs-p4-q9aiii', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(a)(iii) State the name of component S.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q9aiii","points":1,"display":"light-emitting diode (LED)","status":"official","parts":[{"id":"answer","accepted":["light emitting diode","light-emitting diode","led"],"points":1,"normalizer":"text"}]}'::jsonb, null, 1, 47),
  ('cie-igcse-cs-p4-q9bi', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(b)(i) Complete the energy-transfer diagram for the toy car: ___ energy in the battery → ___ energy of the car.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q9bi","points":2,"display":"chemical energy → kinetic energy","status":"official","parts":[{"id":"input","accepted":["chemical","chemical energy"],"points":1,"normalizer":"text"},{"id":"output","accepted":["kinetic","kinetic energy"],"points":1,"normalizer":"text"}]}'::jsonb, null, 2, 48),
  ('cie-igcse-cs-p4-q9bii', 'cie-igcse-combined-science-paper-4-extended', 'Physics 7–9', '(b)(ii) The car transfers 32 J of useful energy in 10 s and the battery power is 3.6 W. Calculate the efficiency.', '{"source":"mathMultiPart","id":"cie-igcse-cs-p4-q9bii","points":3,"display":"3.2 ÷ 3.6 × 100 = 88.9%","status":"official","parts":[{"id":"power","accepted":[],"keywords":[["32","10"],["3.2"],["power","energy","time"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"formula","accepted":[],"keywords":[["3.2","3.6","100"],["useful","power","input","power"]],"points":1,"normalizer":"keywords","reviewRecommended":false},{"id":"answer","accepted":["88.9","88.9%","88.89","88.888"],"points":3,"normalizer":"text"}]}'::jsonb, null, 3, 49)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  points = excluded.points,
  position = excluded.position;

delete from public.test_questions
where test_id = 'cie-igcse-combined-science-paper-4-extended'
  and id not in ('cie-igcse-cs-p4-q1a', 'cie-igcse-cs-p4-q1bi', 'cie-igcse-cs-p4-q1bii', 'cie-igcse-cs-p4-q1c', 'cie-igcse-cs-p4-q1di', 'cie-igcse-cs-p4-q1dii', 'cie-igcse-cs-p4-q2ai', 'cie-igcse-cs-p4-q2aii', 'cie-igcse-cs-p4-q2b', 'cie-igcse-cs-p4-q2c', 'cie-igcse-cs-p4-q2d', 'cie-igcse-cs-p4-q3ai', 'cie-igcse-cs-p4-q3aii', 'cie-igcse-cs-p4-q3bi', 'cie-igcse-cs-p4-q3bii', 'cie-igcse-cs-p4-q4ai', 'cie-igcse-cs-p4-q4aii', 'cie-igcse-cs-p4-q4b', 'cie-igcse-cs-p4-q4ci', 'cie-igcse-cs-p4-q4cii', 'cie-igcse-cs-p4-q5ai', 'cie-igcse-cs-p4-q5aii', 'cie-igcse-cs-p4-q5aiii', 'cie-igcse-cs-p4-q5bi', 'cie-igcse-cs-p4-q5bii', 'cie-igcse-cs-p4-q5biii', 'cie-igcse-cs-p4-q5c', 'cie-igcse-cs-p4-q6a', 'cie-igcse-cs-p4-q6b', 'cie-igcse-cs-p4-q6ci', 'cie-igcse-cs-p4-q6cii', 'cie-igcse-cs-p4-q6di', 'cie-igcse-cs-p4-q6dii', 'cie-igcse-cs-p4-q7ai', 'cie-igcse-cs-p4-q7aii', 'cie-igcse-cs-p4-q7aiii', 'cie-igcse-cs-p4-q7b', 'cie-igcse-cs-p4-q8ai', 'cie-igcse-cs-p4-q8aii', 'cie-igcse-cs-p4-q8bi', 'cie-igcse-cs-p4-q8bii', 'cie-igcse-cs-p4-q8c', 'cie-igcse-cs-p4-q8di', 'cie-igcse-cs-p4-q8dii', 'cie-igcse-cs-p4-q9ai', 'cie-igcse-cs-p4-q9aii', 'cie-igcse-cs-p4-q9aiii', 'cie-igcse-cs-p4-q9bi', 'cie-igcse-cs-p4-q9bii');

create or replace function annotation_segment_distance(
  p_x numeric,
  p_y numeric,
  p_start_x numeric,
  p_start_y numeric,
  p_end_x numeric,
  p_end_y numeric
)
returns numeric
language plpgsql
immutable
as $$
declare
  dx numeric := p_end_x - p_start_x;
  dy numeric := p_end_y - p_start_y;
  length_squared numeric := dx * dx + dy * dy;
  projection numeric;
  nearest_x numeric;
  nearest_y numeric;
begin
  if length_squared = 0 then
    return sqrt(power(p_x - p_start_x, 2) + power(p_y - p_start_y, 2));
  end if;
  projection := greatest(0, least(1, ((p_x - p_start_x) * dx + (p_y - p_start_y) * dy) / length_squared));
  nearest_x := p_start_x + projection * dx;
  nearest_y := p_start_y + projection * dy;
  return sqrt(power(p_x - nearest_x, 2) + power(p_y - nearest_y, 2));
end;
$$;

create or replace function diagram_annotation_details(
  p_question_id text,
  p_answer_key jsonb,
  p_answers jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
stable
as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  geometry jsonb := coalesce(p_answer_key->'geometry', '{}'::jsonb);
  variant text := coalesce(p_answer_key->>'variant', geometry->>'variant');
  possible numeric := question_points(p_answer_key);
  is_correct boolean := false;
  details jsonb := '{}'::jsonb;
  point_text text;
  x numeric;
  y numeric;
  start_x numeric;
  start_y numeric;
  end_x numeric;
  end_y numeric;
  label_x numeric;
  label_y numeric;
  point_count integer := 0;
  first_y numeric;
  last_y numeric;
  apex_x numeric;
  apex_y numeric;
  start_correct boolean := false;
  peak_correct boolean := false;
  label_correct boolean := false;
begin
  if variant = 'point' then
    x := ray_coordinate(response->>'point', 1);
    y := ray_coordinate(response->>'point', 2);
    is_correct := x is not null and y is not null and annotation_segment_distance(
      x,
      y,
      (geometry->'segment'->'start'->>'x')::numeric,
      (geometry->'segment'->'start'->>'y')::numeric,
      (geometry->'segment'->'end'->>'x')::numeric,
      (geometry->'segment'->'end'->>'y')::numeric
    ) <= (geometry->>'tolerance')::numeric;
    details := jsonb_build_object('onDeceleratingSegment', is_correct);
  elsif variant = 'arrow' then
    start_x := ray_coordinate(response->>'start', 1);
    start_y := ray_coordinate(response->>'start', 2);
    end_x := ray_coordinate(response->>'end', 1);
    end_y := ray_coordinate(response->>'end', 2);
    label_x := ray_coordinate(response->>'label', 1);
    label_y := ray_coordinate(response->>'label', 2);

    start_correct := start_x is not null and start_y is not null and
      sqrt(power(start_x - (geometry->'start'->>'x')::numeric, 2) + power(start_y - (geometry->'start'->>'y')::numeric, 2))
      <= (geometry->>'endpointTolerance')::numeric;
    peak_correct := end_x is not null and end_y is not null and
      sqrt(power(end_x - (geometry->'peak'->>'x')::numeric, 2) + power(end_y - (geometry->'peak'->>'y')::numeric, 2))
      <= (geometry->>'endpointTolerance')::numeric;
    label_correct := label_x is not null and label_y is not null and end_y is not null and
      sqrt(
        power(label_x - (coalesce(start_x, (geometry->'start'->>'x')::numeric) - 0.025), 2) +
        power(label_y - ((coalesce(start_y, (geometry->'start'->>'y')::numeric) + end_y) / 2), 2)
      ) <= (geometry->>'labelTolerance')::numeric;
    is_correct := start_correct and peak_correct and label_correct;
    details := jsonb_build_object(
      'startCorrect', start_correct,
      'peakCorrect', peak_correct,
      'labelCorrect', label_correct
    );
  elsif variant = 'curve' then
    for point_text in
      select value from jsonb_array_elements_text(coalesce(response->'points', '[]'::jsonb)) as points(value)
    loop
      x := ray_coordinate(point_text, 1);
      y := ray_coordinate(point_text, 2);
      if x is not null and y is not null and
        x between (geometry->'plot'->>'minX')::numeric and (geometry->'plot'->>'maxX')::numeric and
        y between (geometry->'plot'->>'minY')::numeric and (geometry->'plot'->>'maxY')::numeric
      then
        point_count := point_count + 1;
        if first_y is null then first_y := y; end if;
        last_y := y;
        if apex_y is null or y < apex_y then
          apex_y := y;
          apex_x := x;
        end if;
      end if;
    end loop;
    is_correct := point_count >= 8 and
      apex_x between (geometry->'optimum'->>'minX')::numeric and (geometry->'optimum'->>'maxX')::numeric and
      first_y - apex_y >= (geometry->>'baselineTolerance')::numeric and
      last_y - apex_y >= (geometry->>'baselineTolerance')::numeric;
    details := jsonb_build_object(
      'enoughPoints', point_count >= 8,
      'optimumCorrect', coalesce(apex_x between (geometry->'optimum'->>'minX')::numeric and (geometry->'optimum'->>'maxX')::numeric, false),
      'bellShape', coalesce(
        first_y - apex_y >= (geometry->>'baselineTolerance')::numeric and
        last_y - apex_y >= (geometry->>'baselineTolerance')::numeric,
        false
      )
    );
  end if;

  return jsonb_build_object(
    'parts',
    jsonb_build_array(
      jsonb_build_object(
        'id', variant,
        'response', response,
        'score', case when is_correct then possible else 0 end,
        'possible', possible,
        'correct', is_correct
      ) || details
    )
  );
end;
$$;

create or replace function answer_score(p_question_id text, p_answer_key jsonb, p_response text, p_answers jsonb default '{}'::jsonb)
returns numeric
language plpgsql
stable
as $$
declare
  source_name text := p_answer_key->>'source';
  possible numeric := question_points(p_answer_key);
  raw_score numeric := 0;
  math_details jsonb;
  correct_count integer := 0;
begin
  if source_name = 'questionMap' then
    if normalize_answer(p_response) in (
      select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') as accepted(value)
    ) then
      return possible;
    end if;
    return 0;
  elsif source_name in ('aiGrade', 'aiSplitGrade') then
    raw_score := coalesce((p_answers->'aiGrades'->p_question_id->>'score')::numeric, 0);
    return least(greatest(raw_score, 0), possible);
  elsif source_name = 'mathMultiPart' then
    math_details := math_part_scores(p_question_id, p_answer_key, p_answers);
    if p_answer_key ? 'scoreThresholds' then
      select count(*) into correct_count
      from jsonb_array_elements(coalesce(math_details->'parts', '[]'::jsonb)) as parts(value)
      where coalesce((value->>'correct')::boolean, false);

      select coalesce(max((value->>'points')::numeric), 0) into raw_score
      from jsonb_array_elements(coalesce(p_answer_key->'scoreThresholds', '[]'::jsonb)) as thresholds(value)
      where correct_count >= coalesce((value->>'minCorrect')::integer, 0);
      return least(greatest(raw_score, 0), possible);
    end if;
    select coalesce(sum((value->>'score')::numeric), 0) into raw_score
    from jsonb_array_elements(coalesce(math_details->'parts', '[]'::jsonb)) as parts(value);
    return least(greatest(raw_score, 0), possible);
  elsif source_name = 'rayDiagram' then
    math_details := ray_diagram_details(p_question_id, p_answer_key, p_answers);
    select coalesce(sum((value->>'score')::numeric), 0) into raw_score
    from jsonb_array_elements(coalesce(math_details->'parts', '[]'::jsonb)) as parts(value);
    return least(greatest(raw_score, 0), possible);
  elsif source_name = 'diagramAnnotation' then
    math_details := diagram_annotation_details(p_question_id, p_answer_key, p_answers);
    select coalesce(sum((value->>'score')::numeric), 0) into raw_score
    from jsonb_array_elements(coalesce(math_details->'parts', '[]'::jsonb)) as parts(value);
    return least(greatest(raw_score, 0), possible);
  elsif source_name = 'connections' then
    return case when p_response = p_answer_key->>'target' then possible else 0 end;
  elsif source_name in ('textAnswers', 'rwAnswers') then
    if normalize_answer(p_response) in (
      select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') as accepted(value)
    ) then
      return possible;
    end if;
    return 0;
  elsif source_name = 'choices' then
    return case when p_response = p_answer_key->>'correct' then possible else 0 end;
  elsif source_name = 'colours' then
    return case when lower(p_response) = lower(p_answer_key->>'colour') then possible else 0 end;
  end if;
  return 0;
end;
$$;

create or replace function grading_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
begin
  if p_answer_key->>'source' in ('aiGrade', 'aiSplitGrade') then
    return coalesce(p_answers->'aiGrades'->p_question_id, '{}'::jsonb);
  elsif p_answer_key->>'source' = 'mathMultiPart' then
    return math_part_scores(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'rayDiagram' then
    return ray_diagram_details(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'diagramAnnotation' then
    return diagram_annotation_details(p_question_id, p_answer_key, p_answers);
  end if;
  return '{}'::jsonb;
end;
$$;

create or replace function response_display(p_question_id text, p_answer_key jsonb, p_response text)
returns text
language plpgsql
stable
as $$
declare
  response_json jsonb;
  part_key jsonb;
  part_id text;
  raw_json jsonb;
  raw_text text;
  items text[] := array[]::text[];
begin
  if p_response is null or p_response = '' then return 'No answer'; end if;
  if p_answer_key->>'source' = 'mathMultiPart' then
    response_json := p_response::jsonb;
    if response_json = '{}'::jsonb then return 'No answer'; end if;
    if jsonb_typeof(response_json) = 'string' then return coalesce(response_json #>> '{}', 'No answer'); end if;
    for part_key in select value from jsonb_array_elements(coalesce(p_answer_key->'parts', '[]'::jsonb))
    loop
      part_id := part_key->>'id';
      raw_json := response_json->part_id;
      if raw_json is null then
        raw_text := '';
      elsif jsonb_typeof(raw_json) = 'array' then
        select coalesce(string_agg(value, ', ' order by value), '') into raw_text
        from jsonb_array_elements_text(raw_json) as response(value);
      else
        raw_text := response_json->>part_id;
      end if;
      if coalesce(raw_text, '') <> '' then items := array_append(items, part_id || ': ' || raw_text); end if;
    end loop;
    if array_length(items, 1) is null then return 'No answer'; end if;
    return array_to_string(items, '; ');
  elsif p_answer_key->>'source' = 'rayDiagram' then
    response_json := p_response::jsonb;
    if response_json = '{}'::jsonb then return 'No answer'; end if;
    return concat_ws(
      '; ',
      case when coalesce(response_json->>'normalEnd', '') <> '' then 'normal: ' || response_json->>'normalEnd' end,
      case when coalesce(response_json->>'labelPoint', '') <> '' then 'label i: ' || response_json->>'labelPoint' end,
      case when coalesce(response_json->>'reflectedEnd', '') <> '' then 'reflected ray: ' || response_json->>'reflectedEnd' end
    );
  elsif p_answer_key->>'source' = 'diagramAnnotation' then
    response_json := p_response::jsonb;
    if response_json = '{}'::jsonb then return 'No annotation'; end if;
    return initcap(coalesce(p_answer_key->>'variant', 'diagram')) || ' annotation recorded';
  elsif p_answer_key->>'source' = 'choices' then
    return upper(p_response);
  elsif p_answer_key->>'source' = 'colours' then
    return case lower(p_response)
      when '#ef4444' then 'red'
      when '#f97316' then 'orange'
      when '#facc15' then 'yellow'
      when '#22c55e' then 'green'
      when '#38bdf8' then 'blue'
      when '#a855f7' then 'purple'
      when '#f472b6' then 'pink'
      when '#8b5a2b' then 'brown'
      else p_response
    end;
  end if;
  return p_response;
end;
$$;

-- Paper 6 final scoring overrides are appended below.
create or replace function answer_response(p_answer_key jsonb, p_answers jsonb)
returns text
language plpgsql
stable
as $$
declare
  source_name text := p_answer_key->>'source';
begin
  if source_name = 'questionMap' then return coalesce(p_answers->>(p_answer_key->>'id'), '');
  elsif source_name in ('aiGrade', 'aiSplitGrade') then return coalesce(p_answers->>(p_answer_key->>'id'), '');
  elsif source_name in ('mathMultiPart', 'rayDiagram', 'diagramAnnotation', 'biologicalDrawing', 'practicalGraph', 'virtualMeasurement', 'dependent') then
    return coalesce((p_answers->(p_answer_key->>'id'))::text, '');
  elsif source_name = 'connections' then return coalesce(p_answers->'connections'->>(p_answer_key->>'object'), '');
  elsif source_name = 'textAnswers' then return coalesce(p_answers->'textAnswers'->>(p_answer_key->>'id'), '');
  elsif source_name = 'choices' then return coalesce(p_answers->'choices'->>(p_answer_key->>'id'), '');
  elsif source_name = 'colours' then return coalesce(p_answers->'colours'->>(p_answer_key->>'region'), '');
  elsif source_name = 'rwAnswers' then return coalesce(p_answers->'rwAnswers'->>(p_answer_key->>'id'), '');
  end if;
  return '';
end;
$$;

create or replace function answer_score(p_question_id text, p_answer_key jsonb, p_response text, p_answers jsonb default '{}'::jsonb)
returns numeric
language plpgsql
stable
as $$
declare
  source_name text := p_answer_key->>'source';
  possible numeric := question_points(p_answer_key);
  raw_score numeric := 0;
  details jsonb;
  correct_count integer := 0;
  category_count integer := 0;
begin
  if source_name = 'questionMap' then
    return case when normalize_answer(p_response) in (select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') accepted(value)) then possible else 0 end;
  elsif source_name in ('aiGrade', 'aiSplitGrade') then
    return least(greatest(coalesce((p_answers->'aiGrades'->p_question_id->>'score')::numeric, 0), 0), possible);
  elsif source_name = 'mathMultiPart' then
    details := math_part_scores(p_question_id, p_answer_key, p_answers);
    if p_answer_key->>'scoringStrategy' = 'investigationPlan' then
      select count(distinct key_part.value->>'category'), count(*)
      into category_count, correct_count
      from jsonb_array_elements(p_answer_key->'parts') with ordinality key_part(value, ordinality)
      join jsonb_array_elements(details->'parts') with ordinality scored(value, ordinality) using (ordinality)
      where coalesce((scored.value->>'correct')::boolean, false);
      raw_score := case when category_count < 5 then category_count else 5 + least(2, greatest(0, correct_count - 5)) end;
      return least(raw_score, possible);
    elsif p_answer_key ? 'scoreThresholds' then
      select count(*) into correct_count from jsonb_array_elements(details->'parts') parts(value) where coalesce((value->>'correct')::boolean, false);
      select coalesce(max((value->>'points')::numeric), 0) into raw_score
      from jsonb_array_elements(p_answer_key->'scoreThresholds') thresholds(value)
      where correct_count >= coalesce((value->>'minCorrect')::integer, 0);
      return least(raw_score, possible);
    end if;
  elsif source_name = 'rayDiagram' then details := ray_diagram_details(p_question_id, p_answer_key, p_answers);
  elsif source_name = 'diagramAnnotation' then
    details := case when p_answer_key->>'variant' = 'doubleArrow'
      then p6_double_arrow_details(p_question_id, p_answer_key, p_answers)
      else diagram_annotation_details(p_question_id, p_answer_key, p_answers) end;
  elsif source_name = 'biologicalDrawing' then details := p6_biological_drawing_details(p_question_id, p_answer_key, p_answers);
  elsif source_name = 'practicalGraph' then details := p6_practical_graph_details(p_question_id, p_answer_key, p_answers);
  elsif source_name = 'virtualMeasurement' then details := p6_virtual_measurement_details(p_question_id, p_answer_key, p_answers);
  elsif source_name = 'dependent' then details := p6_dependent_details(p_question_id, p_answer_key, p_answers);
  elsif source_name = 'connections' then return case when p_response = p_answer_key->>'target' then possible else 0 end;
  elsif source_name in ('textAnswers', 'rwAnswers') then
    return case when normalize_answer(p_response) in (select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') accepted(value)) then possible else 0 end;
  elsif source_name = 'choices' then return case when p_response = p_answer_key->>'correct' then possible else 0 end;
  elsif source_name = 'colours' then return case when lower(p_response) = lower(p_answer_key->>'colour') then possible else 0 end;
  else return 0;
  end if;
  select coalesce(sum((value->>'score')::numeric), 0) into raw_score from jsonb_array_elements(coalesce(details->'parts', '[]'::jsonb)) parts(value);
  return least(greatest(raw_score, 0), possible);
end;
$$;

create or replace function grading_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb
language plpgsql
stable
as $$
begin
  if p_answer_key->>'source' in ('aiGrade', 'aiSplitGrade') then return coalesce(p_answers->'aiGrades'->p_question_id, '{}'::jsonb);
  elsif p_answer_key->>'source' = 'mathMultiPart' then return math_part_scores(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'rayDiagram' then return ray_diagram_details(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'diagramAnnotation' then
    return case when p_answer_key->>'variant' = 'doubleArrow'
      then p6_double_arrow_details(p_question_id, p_answer_key, p_answers)
      else diagram_annotation_details(p_question_id, p_answer_key, p_answers) end;
  elsif p_answer_key->>'source' = 'biologicalDrawing' then return p6_biological_drawing_details(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'practicalGraph' then return p6_practical_graph_details(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'virtualMeasurement' then return p6_virtual_measurement_details(p_question_id, p_answer_key, p_answers);
  elsif p_answer_key->>'source' = 'dependent' then return p6_dependent_details(p_question_id, p_answer_key, p_answers);
  end if;
  return '{}'::jsonb;
end;
$$;

create or replace function response_display(p_question_id text, p_answer_key jsonb, p_response text)
returns text
language plpgsql
stable
as $$
declare
  response_json jsonb;
  part_key jsonb;
  part_id text;
  raw_json jsonb;
  raw_text text;
  items text[] := array[]::text[];
begin
  if p_response is null or p_response = '' then return 'No answer'; end if;
  if p_answer_key->>'source' in ('mathMultiPart', 'dependent') then
    response_json := p_response::jsonb;
    if response_json = '{}'::jsonb then return 'No answer'; end if;
    if jsonb_typeof(response_json) = 'string' then return coalesce(response_json #>> '{}', 'No answer'); end if;
    for part_key in select value from jsonb_array_elements(coalesce(p_answer_key->'parts', '[]'::jsonb))
    loop
      part_id := part_key->>'id';
      raw_json := response_json->part_id;
      if raw_json is null then raw_text := '';
      elsif jsonb_typeof(raw_json) = 'array' then select coalesce(string_agg(value, ', '), '') into raw_text from jsonb_array_elements_text(raw_json) response(value);
      else raw_text := response_json->>part_id;
      end if;
      if coalesce(raw_text, '') <> '' then items := array_append(items, part_id || ': ' || raw_text); end if;
    end loop;
    if array_length(items, 1) is null then
      select coalesce(string_agg(key || ': ' || (value #>> '{}'), '; '), 'No answer') into raw_text from jsonb_each(response_json);
      return raw_text;
    end if;
    return array_to_string(items, '; ');
  elsif p_answer_key->>'source' in ('rayDiagram', 'diagramAnnotation', 'biologicalDrawing', 'practicalGraph', 'virtualMeasurement') then
    response_json := p_response::jsonb;
    if response_json = '{}'::jsonb then return 'No answer'; end if;
    return case p_answer_key->>'source'
      when 'biologicalDrawing' then 'Biological drawing recorded'
      when 'practicalGraph' then 'Graph response recorded'
      when 'virtualMeasurement' then 'Virtual measurements recorded'
      else initcap(coalesce(p_answer_key->>'variant', 'diagram')) || ' annotation recorded'
    end;
  elsif p_answer_key->>'source' = 'choices' then return upper(p_response);
  end if;
  return p_response;
end;
$$;
-- SPIP Year 8 Science pre-test content and scoring.
begin;

insert into public.tests (id, title, subject, level, status, total_points, app_path)
values ('spip-year-8-science-pre', 'SPIP Year 8 Science Pre-test', 'Science', 'SPIP Year 8', 'active', 50, '/tests/spip-year-8-science-pre/start')
on conflict (id) do update set
  title = excluded.title,
  subject = excluded.subject,
  level = excluded.level,
  status = excluded.status,
  total_points = excluded.total_points,
  app_path = excluded.app_path;

insert into public.test_questions (id, test_id, part, prompt, answer_key, transcript_ref, points, position)
values
('spip-y8s-q1a','spip-year-8-science-pre','Questions 1-4','(a) Describe two adaptations shown in the drawing that enable the bat to fly.',$json${"source":"conceptGroups","id":"spip-y8s-q1a","points":2,"display":"Any two: webbed forelimbs/wings; smooth surface; large surface area","fields":["adaptation1","adaptation2"],"concepts":[{"id":"wings","keywords":[["wing"],["webbed","forelimb"]],"points":1},{"id":"smooth","keywords":[["smooth"]],"points":1},{"id":"large-area","keywords":[["large","surface"],["large","wing"],["wide","wing"]],"points":1}]}$json$::jsonb,null,2,1),
('spip-y8s-q1b','spip-year-8-science-pre','Questions 1-4','(b) The bat''s mouth is adapted to catch and eat large insects. Suggest how the mouth is adapted.',$json${"source":"conceptGroups","id":"spip-y8s-q1b","points":1,"display":"Large/wide mouth; pointed, sharp or many teeth; long/large tongue","fields":["answer"],"concepts":[{"id":"large-mouth","keywords":[["large","mouth"],["wide","mouth"]],"points":1},{"id":"teeth","keywords":[["sharp","teeth"],["pointed","teeth"],["many","teeth"]],"points":1},{"id":"tongue","keywords":[["long","tongue"],["large","tongue"]],"points":1}]}$json$::jsonb,null,1,2),
('spip-y8s-q2a','spip-year-8-science-pre','Questions 1-4','(a) Match each scooter part to the material used to make it.',$json${"source":"mathMultiPart","id":"spip-y8s-q2a","points":2,"display":"Frame: steel; tyre: rubber","parts":[{"id":"frame","accepted":["steel"],"points":1},{"id":"tyre","accepted":["rubber"],"points":1}]}$json$::jsonb,null,2,3),
('spip-y8s-q2b','spip-year-8-science-pre','Questions 1-4','(b) Some scooters have a frame made of aluminium. Write down two properties of aluminium that make it useful for making the frame.',$json${"source":"conceptGroups","id":"spip-y8s-q2b","points":2,"display":"Any two: strong, lightweight/low density, shiny, malleable, rigid/not brittle, does not corrode","fields":["property1","property2"],"concepts":[{"id":"strong","keywords":[["strong"]],"points":1},{"id":"lightweight","keywords":[["lightweight"],["low","density"]],"points":1},{"id":"shiny","keywords":[["shiny"]],"points":1},{"id":"malleable","keywords":[["malleable"]],"points":1},{"id":"rigid","keywords":[["rigid"],["not","brittle"]],"points":1},{"id":"corrosion","keywords":[["does not","corrode"],["doesn't","corrode"],["not","rust"],["does not","rust"]],"points":1}]}$json$::jsonb,null,2,4),
('spip-y8s-q3a','spip-year-8-science-pre','Questions 1-4','(a) Why does the Sun appear to move in the sky during the day?',$json${"source":"conceptGroups","id":"spip-y8s-q3a","points":1,"display":"The Earth moves/rotates/spins (not orbiting the Sun)","fields":["answer"],"concepts":[{"id":"rotation","keywords":[["earth","rotat"],["earth","spin"],["earth","move"]],"excludedTerms":["orbit","around the sun","round the sun"],"points":1}]}$json$::jsonb,null,1,5),
('spip-y8s-q3b','spip-year-8-science-pre','Questions 1-4','(b) Why is the position of the Sun in the summer sky different from its position in the winter sky?',$json${"source":"mathMultiPart","id":"spip-y8s-q3b","points":1,"display":"The Earth has a tilted axis","parts":[{"id":"answer","accepted":["earth tilted"],"points":1}]}$json$::jsonb,null,1,6),
('spip-y8s-q4a','spip-year-8-science-pre','Questions 1-4','(a) Why did Louis Pasteur boil the broth at the beginning of the experiment?',$json${"source":"conceptGroups","id":"spip-y8s-q4a","points":1,"display":"To kill/destroy microorganisms, microbes or bacteria; or sterilise the broth","fields":["answer"],"concepts":[{"id":"sterilise","keywords":[["kill","microorgan"],["kill","microbe"],["kill","bacteria"],["destroy","microorgan"],["destroy","microbe"],["destroy","bacteria"],["sterilis"],["steriliz"]],"points":1}]}$json$::jsonb,null,1,7),
('spip-y8s-q4b','spip-year-8-science-pre','Questions 1-4','(b) Why did no microorganisms grow in step B?',$json${"source":"conceptGroups","id":"spip-y8s-q4b","points":1,"display":"Microorganisms were caught in the bend or could not get into the broth","fields":["answer"],"concepts":[{"id":"blocked","keywords":[["microorgan","caught","bend"],["bacteria","caught","bend"],["microbe","caught","bend"],["microorgan","not reach","broth"],["bacteria","not reach","broth"],["microbe","not reach","broth"],["microorgan","could not","reach"],["bacteria","could not","reach"],["microbe","could not","reach"],["microorgan","couldn't","broth"],["bacteria","couldn't","broth"],["microbe","couldn't","broth"],["microorgan","not","get","broth"],["bacteria","not","get","broth"],["microbe","not","get","broth"]],"points":1}]}$json$::jsonb,null,1,8),
('spip-y8s-q5a','spip-year-8-science-pre','Questions 5-8','(a) What is the name of apparatus X?',$json${"source":"mathMultiPart","id":"spip-y8s-q5a","points":1,"display":"thermometer","parts":[{"id":"answer","accepted":["thermometer","a thermometer"],"points":1}]}$json$::jsonb,null,1,9),
('spip-y8s-q5bi','spip-year-8-science-pre','Questions 5-8','(b)(i) The table shows Oliver''s results. Describe the pattern in these results after the first two minutes.',$json${"source":"conceptGroups","id":"spip-y8s-q5bi","points":1,"display":"The temperature increases as heating time increases","fields":["answer"],"concepts":[{"id":"increase","keywords":[["temperature","increase","time"],["gets","hotter","time"]],"points":1}]}$json$::jsonb,null,1,10),
('spip-y8s-q5bii','spip-year-8-science-pre','Questions 5-8','(b)(ii) Which result does not fit this pattern?',$json${"source":"mathMultiPart","id":"spip-y8s-q5bii","points":1,"display":"50°C","parts":[{"id":"answer","accepted":["50","50 c","50°c"],"points":1}]}$json$::jsonb,null,1,11),
('spip-y8s-q5c','spip-year-8-science-pre','Questions 5-8','(c) Complete the sentences about the particles during heating.',$json${"source":"mathMultiPart","id":"spip-y8s-q5c","points":2,"display":"solid to liquid; energy; faster/apart","parts":[{"id":"from","accepted":["solid","a solid"],"points":1},{"id":"to","accepted":["liquid","a liquid"],"points":1},{"id":"gain","accepted":["energy","heat energy","thermal energy"],"points":1},{"id":"move","accepted":["faster","further apart","apart","more quickly","quicker"],"points":1}],"markGroups":[{"id":"state-change","partIds":["from","to"],"minCorrect":2,"points":1},{"id":"particles","partIds":["gain","move"],"minCorrect":2,"points":1}]}$json$::jsonb,null,2,12),
('spip-y8s-q6','spip-year-8-science-pre','Questions 5-8','The Earth is made of several layers. The diagram shows the different layers of the Earth. Complete the sentences about the structure of the Earth.',$json${"source":"mathMultiPart","id":"spip-y8s-q6","points":4,"display":"core; magma; lava; igneous","parts":[{"id":"centre","accepted":["core","the core","inner core","outer core","the inner core","the outer core"],"points":1},{"id":"mantle","accepted":["magma"],"points":1},{"id":"erupts","accepted":["lava"],"points":1},{"id":"rock","accepted":["igneous","igneous rock","basalt","granite","pumice"],"points":1}]}$json$::jsonb,null,4,13),
('spip-y8s-q7a','spip-year-8-science-pre','Questions 5-8','(a) A 100 N driving force acts forwards and a 60 N force acts backwards. What happens to the truck?',$json${"source":"mathMultiPart","id":"spip-y8s-q7a","points":1,"display":"speeds up","parts":[{"id":"answer","accepted":["speeds up"],"points":1}]}$json$::jsonb,null,1,14),
('spip-y8s-q7b','spip-year-8-science-pre','Questions 5-8','(b) Name the 60 N force acting against the driving force.',$json${"source":"mathMultiPart","id":"spip-y8s-q7b","points":1,"display":"friction / air resistance / resistance / drag","parts":[{"id":"answer","accepted":["friction","air resistance","resistance","drag"],"points":1}]}$json$::jsonb,null,1,15),
('spip-y8s-q7ci','spip-year-8-science-pre','Questions 5-8','(c)(i) Draw one arrow on or next to the truck to show its weight.',$json${"source":"diagramAnnotation","id":"spip-y8s-q7ci","points":1,"display":"One downward arrow on or next to the truck","variant":"directionArrow","geometry":{"variant":"directionArrow","region":{"minX":0.04,"maxX":0.96,"minY":0.08,"maxY":0.95},"direction":"down","angleToleranceDegrees":28,"minLength":0.08}}$json$::jsonb,null,1,16),
('spip-y8s-q7cii','spip-year-8-science-pre','Questions 5-8','(c)(ii) The weight of the truck is increased. What does gravity do to the truck?',$json${"source":"mathMultiPart","id":"spip-y8s-q7cii","points":1,"display":"moves it downwards","parts":[{"id":"answer","accepted":["moves it downwards"],"points":1}]}$json$::jsonb,null,1,17),
('spip-y8s-q8a','spip-year-8-science-pre','Questions 5-8','(a) Measure the length of the three seeds in millimetres. Put each length in the box below the seed.',$json${"source":"virtualMeasurement","id":"spip-y8s-q8a","points":1,"display":"19-20 mm; 18-19 mm; 20-21 mm","measurements":[{"id":"seed1","label":"Seed 1","unit":"mm","expected":19.5,"tolerance":0.55,"calibration":28.4,"start":{"x":0.17,"y":0.24},"end":{"x":0.17,"y":0.93}},{"id":"seed2","label":"Seed 2","unit":"mm","expected":18.5,"tolerance":0.55,"calibration":28.4,"start":{"x":0.41,"y":0.27},"end":{"x":0.41,"y":0.93}},{"id":"seed3","label":"Seed 3","unit":"mm","expected":20.5,"tolerance":0.55,"calibration":28.4,"start":{"x":0.69,"y":0.21},"end":{"x":0.69,"y":0.93}}],"scoringStrategy":"allCorrect"}$json$::jsonb,null,1,18),
('spip-y8s-q8b','spip-year-8-science-pre','Questions 5-8','(b) Add the three measured seeds to the tally chart and complete the affected totals.',$json${"source":"tallyTable","id":"spip-y8s-q8b","points":3,"display":"ECF totals: 16-17 = 12; 18-19 = 17 or 18; 20-21 = 9 or 10","sourceQuestionId":"spip-y8s-q8a","bins":[{"id":"14-15","label":"14-15","min":14,"max":15,"baseCount":6,"editable":false},{"id":"16-17","label":"16-17","min":16,"max":17,"baseCount":12,"editable":true},{"id":"18-19","label":"18-19","min":18,"max":19,"baseCount":16,"editable":true},{"id":"20-21","label":"20-21","min":20,"max":21,"baseCount":8,"editable":true},{"id":"22-23","label":"22-23","min":22,"max":23,"baseCount":5,"editable":false}],"measurementIds":["seed1","seed2","seed3"],"measurementCalibrations":{"seed1":28.4,"seed2":28.4,"seed3":28.4}}$json$::jsonb,null,3,19),
('spip-y8s-q8c','spip-year-8-science-pre','Questions 5-8','(c) Use the tally chart to complete the histogram on the grid. Label the y-axis. The x-axis has been done for you.',$json${"source":"histogram","id":"spip-y8s-q8c","points":3,"display":"Y-axis: total number of seeds; bars follow the completed tally totals","sourceQuestionId":"spip-y8s-q8b","categories":[{"id":"14-15","label":"14-15","fixedValue":6},{"id":"16-17","label":"16-17"},{"id":"18-19","label":"18-19"},{"id":"20-21","label":"20-21"},{"id":"22-23","label":"22-23","fixedValue":5}],"yMaxOptions":[20,25,30],"axisKeywords":[["number","seed"],["total","seed"],["frequency"]]}$json$::jsonb,null,3,20),
('spip-y8s-q9a','spip-year-8-science-pre','Questions 9-12','(a) Which is the best description of a solution with a pH of 5?',$json${"source":"mathMultiPart","id":"spip-y8s-q9a","points":1,"display":"weakly acidic","parts":[{"id":"answer","accepted":["weakly acidic"],"points":1}]}$json$::jsonb,null,1,21),
('spip-y8s-q9b','spip-year-8-science-pre','Questions 9-12','(b) What is the pH of a neutral solution?',$json${"source":"mathMultiPart","id":"spip-y8s-q9b","points":1,"display":"7","parts":[{"id":"answer","accepted":["7","pH 7"],"points":1}]}$json$::jsonb,null,1,22),
('spip-y8s-q10a','spip-year-8-science-pre','Questions 9-12','(a) To which group of vertebrates do ostriches belong?',$json${"source":"mathMultiPart","id":"spip-y8s-q10a","points":1,"display":"birds / Aves","parts":[{"id":"answer","accepted":["bird","birds","aves","avian","avians"],"points":1}]}$json$::jsonb,null,1,23),
('spip-y8s-q10b','spip-year-8-science-pre','Questions 9-12','(b) Use the drawing to give two reasons for your answer to part (a).',$json${"source":"conceptGroups","id":"spip-y8s-q10b","points":2,"display":"Any two: feathers; beak/bill; wings","fields":["reason1","reason2"],"concepts":[{"id":"feathers","keywords":[["feather"]],"points":1},{"id":"beak","keywords":[["beak"],["bill"]],"points":1},{"id":"wings","keywords":[["wing"]],"points":1}],"dependency":{"questionId":"spip-y8s-q10a","accepted":["bird","birds","aves","avian","avians"]}}$json$::jsonb,null,2,24),
('spip-y8s-q11','spip-year-8-science-pre','Questions 9-12','Match each type of energy to its description.',$json${"source":"mathMultiPart","id":"spip-y8s-q11","points":3,"display":"chemical-food/fuel; elastic-changed shape; gravitational-position; thermal-temperature difference; kinetic-moving","parts":[{"id":"chemical","accepted":["food or fuel"],"points":1},{"id":"elastic","accepted":["changed shape"],"points":1},{"id":"gravitational","accepted":["position"],"points":1},{"id":"thermal","accepted":["temperature difference"],"points":1},{"id":"kinetic","accepted":["moving"],"points":1}],"scoreThresholds":[{"minCorrect":5,"points":3},{"minCorrect":3,"points":2},{"minCorrect":1,"points":1}]}$json$::jsonb,null,3,25),
('spip-y8s-q12a','spip-year-8-science-pre','Questions 9-12','(a) How many of the four statements about friction are true?',$json${"source":"mathMultiPart","id":"spip-y8s-q12a","points":1,"display":"4","parts":[{"id":"answer","accepted":["4"],"points":1}]}$json$::jsonb,null,1,26),
('spip-y8s-q12b','spip-year-8-science-pre','Questions 9-12','(b) Ice skates have thin blades. There is a layer of water between the thin blade and the ice. Explain how this layer of water helps the skater.',$json${"source":"conceptGroups","id":"spip-y8s-q12b","points":2,"display":"Water reduces friction/acts as a lubricant, so the skater can go faster","fields":["answer"],"concepts":[{"id":"lubrication","keywords":[["reduce","friction"],["less","friction"],["lubric"]],"points":1},{"id":"movement","keywords":[["move","faster"],["go","faster"],["skate","faster"],["travel","faster"]],"points":1}]}$json$::jsonb,null,2,27),
('spip-y8s-q13','spip-year-8-science-pre','Questions 13-15','Complete the ocean food chain from top predator to producer. Sunlight is shown below the final box.',$json${"source":"mathMultiPart","id":"spip-y8s-q13","points":2,"display":"killer whale -> dolphin -> fish -> crustacean -> phytoplankton -> sunlight","parts":[{"id":"position1","accepted":["killer whale"],"points":1},{"id":"position2","accepted":["dolphin"],"points":1},{"id":"position3","accepted":["fish"],"points":1},{"id":"position4","accepted":["crustacean"],"points":1},{"id":"position5","accepted":["phytoplankton"],"points":1}],"markGroups":[{"id":"ends","partIds":["position1","position5"],"minCorrect":2,"points":1}],"sequenceGroups":[{"id":"predator-sequence","partIds":["position1","position2","position3","position4","position5"],"acceptedSequence":["dolphin","fish","crustacean"],"points":1}]}$json$::jsonb,null,2,28),
('spip-y8s-q14','spip-year-8-science-pre','Questions 13-15','Write two differences between metals and non-metals, other than melting and boiling points.',$json${"source":"conceptGroups","id":"spip-y8s-q14","points":2,"display":"Any two valid comparisons of heat/electrical conductivity, strength, hardness, ductility, density, malleability, flexibility or sonority","fields":["difference1","difference2"],"concepts":[{"id":"heat-conductivity","keywords":[["metal","conduct","heat","non metal"],["metal","heat","conductor","non metal"]],"points":1},{"id":"electrical-conductivity","keywords":[["metal","conduct","electric","non metal"],["metal","electrical","conductor","non metal"]],"points":1},{"id":"strength","keywords":[["metal","strong","non metal","weak"],["metal","strong","non metal","not"]],"points":1},{"id":"hardness","keywords":[["metal","hard","non metal","soft"],["metal","hard","non metal","not"]],"points":1},{"id":"ductility","keywords":[["metal","ductile","non metal"],["metal","wire","non metal"]],"points":1},{"id":"density","keywords":[["metal","density","non metal"]],"points":1},{"id":"malleability","keywords":[["metal","malleable","non metal"],["metal","shape","non metal","brittle"]],"points":1},{"id":"flexibility","keywords":[["metal","flexible","non metal"]],"points":1},{"id":"sonority","keywords":[["metal","sonorous","non metal"],["metal","ring","non metal"]],"points":1}]}$json$::jsonb,null,2,29),
('spip-y8s-q15a','spip-year-8-science-pre','Questions 13-15','(a) Which planet has the largest orbit?',$json${"source":"mathMultiPart","id":"spip-y8s-q15a","points":1,"display":"Saturn","parts":[{"id":"answer","accepted":["saturn"],"points":1}]}$json$::jsonb,null,1,30),
('spip-y8s-q15b','spip-year-8-science-pre','Questions 13-15','(b) Which planet takes the shortest time to orbit the Sun?',$json${"source":"mathMultiPart","id":"spip-y8s-q15b","points":1,"display":"Mercury","parts":[{"id":"answer","accepted":["mercury"],"points":1}]}$json$::jsonb,null,1,31),
('spip-y8s-q15ci','spip-year-8-science-pre','Questions 13-15','(c)(i) Chen has a weight of 600 N on Earth. Estimate Chen''s weight on Mercury. Circle the correct answer.',$json${"source":"mathMultiPart","id":"spip-y8s-q15ci","points":1,"display":"230 N","parts":[{"id":"answer","accepted":["230 N"],"points":1}]}$json$::jsonb,null,1,32),
('spip-y8s-q15cii','spip-year-8-science-pre','Questions 13-15','(c)(ii) Chen''s friend has a mass of 50 kg on Earth. What is his mass on Venus?',$json${"source":"mathMultiPart","id":"spip-y8s-q15cii","points":1,"display":"50 kg","parts":[{"id":"answer","accepted":["50","50 kg","50kg"],"points":1}]}$json$::jsonb,null,1,33)
on conflict (id) do update set
  test_id = excluded.test_id,
  part = excluded.part,
  prompt = excluded.prompt,
  answer_key = excluded.answer_key,
  transcript_ref = excluded.transcript_ref,
  points = excluded.points,
  position = excluded.position;

delete from public.test_questions
where test_id = 'spip-year-8-science-pre'
  and id not in (
    select 'spip-y8s-' || suffix
    from unnest(array[
      'q1a','q1b','q2a','q2b','q3a','q3b','q4a','q4b','q5a','q5bi','q5bii','q5c','q6',
      'q7a','q7b','q7ci','q7cii','q8a','q8b','q8c','q9a','q9b','q10a','q10b','q11',
      'q12a','q12b','q13','q14','q15a','q15b','q15ci','q15cii'
    ]) suffix
  );

create or replace function public.spip_science_concept_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable as $$
declare
  response_json jsonb := coalesce(p_answers->p_question_id, '""'::jsonb);
  response_text text := '';
  response_norm text;
  field_id text;
  concept jsonb;
  concept_correct boolean;
  excluded boolean;
  dependency jsonb := p_answer_key->'dependency';
  dependency_json jsonb;
  dependency_text text := '';
  dependency_met boolean := true;
  items jsonb := '[]'::jsonb;
begin
  if jsonb_typeof(response_json) = 'string' then
    response_text := coalesce(response_json #>> '{}', '');
  else
    for field_id in select value from jsonb_array_elements_text(coalesce(p_answer_key->'fields', '[]'::jsonb)) loop
      response_text := response_text || ' ' || coalesce(response_json->>field_id, '');
    end loop;
  end if;
  response_norm := normalize_math_answer(response_text, 'text');

  if dependency is not null then
    dependency_json := coalesce(p_answers->(dependency->>'questionId'), '""'::jsonb);
    dependency_text := case when jsonb_typeof(dependency_json) = 'string'
      then coalesce(dependency_json #>> '{}', '')
      else coalesce(dependency_json->>'answer', '') end;
    dependency_met := exists (
      select 1 from jsonb_array_elements_text(coalesce(dependency->'accepted', '[]'::jsonb)) accepted(value)
      where normalize_math_answer(accepted.value, 'text') = normalize_math_answer(dependency_text, 'text')
    );
  end if;

  for concept in select value from jsonb_array_elements(coalesce(p_answer_key->'concepts', '[]'::jsonb)) loop
    excluded := exists (
      select 1 from jsonb_array_elements_text(coalesce(concept->'excludedTerms', '[]'::jsonb)) excluded_term(value)
      where position(normalize_math_answer(excluded_term.value, 'text') in response_norm) > 0
    );
    concept_correct := dependency_met and not excluded and response_norm <> '' and exists (
      select 1
      from jsonb_array_elements(coalesce(concept->'keywords', '[]'::jsonb)) groups(value)
      where not exists (
        select 1 from jsonb_array_elements_text(groups.value) words(word)
        where position(normalize_math_answer(words.word, 'text') in response_norm) = 0
      )
    );
    items := items || jsonb_build_array(jsonb_build_object(
      'id', concept->>'id',
      'score', case when concept_correct then (concept->>'points')::numeric else 0 end,
      'possible', (concept->>'points')::numeric,
      'correct', concept_correct,
      'dependencyMet', dependency_met,
      'excluded', excluded
    ));
  end loop;
  return jsonb_build_object('parts', items);
end;
$$;

create or replace function public.spip_science_direction_arrow_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  start_value text := response->>'start';
  end_value text := response->>'end';
  sx numeric := spip_math_point(start_value, 1);
  sy numeric := spip_math_point(start_value, 2);
  ex numeric := spip_math_point(end_value, 1);
  ey numeric := spip_math_point(end_value, 2);
  geometry jsonb := p_answer_key->'geometry';
  midpoint_x numeric;
  midpoint_y numeric;
  arrow_length numeric;
  arrow_angle numeric;
  region_correct boolean := false;
  direction_correct boolean := false;
  length_correct boolean := false;
  correct boolean := false;
begin
  if sx is not null and sy is not null and ex is not null and ey is not null then
    midpoint_x := (sx + ex) / 2;
    midpoint_y := (sy + ey) / 2;
    arrow_length := sqrt(power(ex - sx, 2) + power(ey - sy, 2));
    arrow_angle := degrees(atan2(ey - sy, ex - sx));
    region_correct := midpoint_x between (geometry->'region'->>'minX')::numeric and (geometry->'region'->>'maxX')::numeric
      and midpoint_y between (geometry->'region'->>'minY')::numeric and (geometry->'region'->>'maxY')::numeric;
    direction_correct := abs(arrow_angle - 90) <= (geometry->>'angleToleranceDegrees')::numeric;
    length_correct := arrow_length >= (geometry->>'minLength')::numeric;
    correct := region_correct and direction_correct and length_correct;
  end if;
  return jsonb_build_object('parts', jsonb_build_array(jsonb_build_object(
    'id', 'directionArrow',
    'score', case when correct then 1 else 0 end,
    'possible', 1,
    'correct', correct,
    'regionCorrect', region_correct,
    'directionCorrect', direction_correct,
    'lengthCorrect', length_correct
  )));
end;
$$;

create or replace function public.spip_science_virtual_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  measurement jsonb;
  measured numeric;
  measurement_correct boolean;
  measurement_items jsonb := '[]'::jsonb;
  base_details jsonb;
  all_correct boolean;
begin
  for measurement in select value from jsonb_array_elements(coalesce(p_answer_key->'measurements', '[]'::jsonb))
  loop
    measured := spip_math_distance(
      response->>((measurement->>'id') || 'Start'),
      response->>((measurement->>'id') || 'End')
    ) * coalesce((measurement->>'calibration')::numeric, 1);
    measurement_correct := measured is not null
      and abs(measured - (measurement->>'expected')::numeric) <= (measurement->>'tolerance')::numeric;
    measurement_items := measurement_items || jsonb_build_array(jsonb_build_object(
      'id', measurement->>'id',
      'score', case when measurement_correct then 1 else 0 end,
      'possible', 1,
      'correct', measurement_correct,
      'measured', measured,
      'expected', (measurement->>'expected')::numeric,
      'unit', measurement->>'unit'
    ));
  end loop;
  base_details := jsonb_build_object('parts', measurement_items);
  if p_answer_key->>'scoringStrategy' <> 'allCorrect' then return base_details; end if;
  select coalesce(bool_and(coalesce((value->>'correct')::boolean, false)), false)
  into all_correct
  from jsonb_array_elements(coalesce(base_details->'parts', '[]'::jsonb)) parts(value);
  return jsonb_build_object('parts', jsonb_build_array(jsonb_build_object(
    'id', 'all-measurements',
    'score', case when all_correct then question_points(p_answer_key) else 0 end,
    'possible', question_points(p_answer_key),
    'correct', all_correct,
    'measurements', base_details->'parts'
  )));
end;
$$;

create or replace function public.spip_science_tally_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  source_response jsonb := coalesce(p_answers->(p_answer_key->>'sourceQuestionId'), '{}'::jsonb);
  bin jsonb;
  measurement_id text;
  calibration numeric;
  measured numeric;
  extra_count integer;
  expected_total integer;
  entered_extra numeric;
  entered_total numeric;
  correct boolean;
  items jsonb := '[]'::jsonb;
begin
  for bin in select value from jsonb_array_elements(coalesce(p_answer_key->'bins', '[]'::jsonb))
  loop
    if not coalesce((bin->>'editable')::boolean, false) then continue; end if;
    extra_count := 0;
    for measurement_id in select value from jsonb_array_elements_text(coalesce(p_answer_key->'measurementIds', '[]'::jsonb))
    loop
      calibration := coalesce((p_answer_key->'measurementCalibrations'->>measurement_id)::numeric, 1);
      measured := spip_math_distance(source_response->>(measurement_id || 'Start'), source_response->>(measurement_id || 'End')) * calibration;
      if measured is not null and round(measured) between (bin->>'min')::integer and (bin->>'max')::integer then
        extra_count := extra_count + 1;
      end if;
    end loop;
    expected_total := (bin->>'baseCount')::integer + extra_count;
    entered_extra := spip_math_numeric_value(response->>((bin->>'id') || 'Tally'));
    entered_total := spip_math_numeric_value(response->>((bin->>'id') || 'Total'));
    correct := entered_extra = extra_count and entered_total = expected_total;
    items := items || jsonb_build_array(jsonb_build_object(
      'id', bin->>'id',
      'score', case when correct then 1 else 0 end,
      'possible', 1,
      'correct', correct,
      'expectedExtra', extra_count,
      'expectedTotal', expected_total
    ));
  end loop;
  return jsonb_build_object('parts', items);
end;
$$;

create or replace function public.spip_science_histogram_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable as $$
declare
  response jsonb := coalesce(p_answers->p_question_id, '{}'::jsonb);
  source_response jsonb := coalesce(p_answers->(p_answer_key->>'sourceQuestionId'), '{}'::jsonb);
  category jsonb;
  expected_value numeric;
  entered_value numeric;
  largest numeric := 0;
  y_max numeric := spip_math_numeric_value(response->>'yMax');
  y_label text := normalize_math_answer(response->>'yLabel', 'text');
  axis_label_correct boolean := false;
  scale_correct boolean := false;
  axis_correct boolean := false;
  editable_count integer := 0;
  correct_bars integer := 0;
  bar_score integer := 0;
  expected jsonb := '[]'::jsonb;
begin
  axis_label_correct := y_label <> '' and exists (
    select 1 from jsonb_array_elements(coalesce(p_answer_key->'axisKeywords', '[]'::jsonb)) groups(value)
    where not exists (
      select 1 from jsonb_array_elements_text(groups.value) words(word)
      where position(normalize_math_answer(words.word, 'text') in y_label) = 0
    )
  );

  for category in select value from jsonb_array_elements(coalesce(p_answer_key->'categories', '[]'::jsonb))
  loop
    if category ? 'fixedValue' then expected_value := (category->>'fixedValue')::numeric;
    else expected_value := spip_math_numeric_value(source_response->>((category->>'id') || 'Total')); end if;
    expected := expected || jsonb_build_array(expected_value);
    if expected_value is not null then largest := greatest(largest, expected_value); end if;
    if not (category ? 'fixedValue') then
      editable_count := editable_count + 1;
      entered_value := spip_math_numeric_value(response->>('bar-' || (category->>'id')));
      if entered_value is not null and expected_value is not null and abs(entered_value - expected_value) < 0.01 then
        correct_bars := correct_bars + 1;
      end if;
    end if;
  end loop;

  scale_correct := y_max is not null and y_max >= largest and largest / nullif(y_max, 0) > 0.5;
  axis_correct := axis_label_correct and scale_correct;
  bar_score := case when correct_bars = editable_count and editable_count > 0 then 2 when correct_bars >= 1 then 1 else 0 end;
  return jsonb_build_object('parts', jsonb_build_array(
    jsonb_build_object('id', 'y-axis', 'score', case when axis_correct then 1 else 0 end, 'possible', 1, 'correct', axis_correct, 'axisLabelCorrect', axis_label_correct, 'scaleCorrect', scale_correct, 'yMax', y_max),
    jsonb_build_object('id', 'bars', 'score', bar_score, 'possible', 2, 'correct', bar_score = 2, 'correctBars', correct_bars, 'expected', expected)
  ));
end;
$$;

create or replace function public.answer_response(p_answer_key jsonb, p_answers jsonb)
returns text language plpgsql stable as $$
declare source_name text := p_answer_key->>'source';
begin
  if source_name='questionMap' then return coalesce(p_answers->>(p_answer_key->>'id'),'');
  elsif source_name in ('aiGrade','aiSplitGrade') then return coalesce(p_answers->>(p_answer_key->>'id'),'');
  elsif source_name in ('mathMultiPart','conceptGroups','rayDiagram','diagramAnnotation','geometryConstruction','biologicalDrawing','practicalGraph','virtualMeasurement','tallyTable','histogram','dependent') then return coalesce((p_answers->(p_answer_key->>'id'))::text,'');
  elsif source_name='connections' then return coalesce(p_answers->'connections'->>(p_answer_key->>'object'),'');
  elsif source_name='textAnswers' then return coalesce(p_answers->'textAnswers'->>(p_answer_key->>'id'),'');
  elsif source_name='choices' then return coalesce(p_answers->'choices'->>(p_answer_key->>'id'),'');
  elsif source_name='colours' then return coalesce(p_answers->'colours'->>(p_answer_key->>'region'),'');
  elsif source_name='rwAnswers' then return coalesce(p_answers->'rwAnswers'->>(p_answer_key->>'id'),''); end if;
  return '';
end;
$$;

create or replace function public.answer_score(p_question_id text, p_answer_key jsonb, p_response text, p_answers jsonb default '{}'::jsonb)
returns numeric language plpgsql stable as $$
declare
  source_name text := p_answer_key->>'source';
  possible numeric := question_points(p_answer_key);
  raw_score numeric := 0;
  details jsonb;
  correct_count integer := 0;
  category_count integer := 0;
  group_key jsonb;
  group_correct integer;
begin
  if source_name='questionMap' then return case when normalize_answer(p_response) in (select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') accepted(value)) then possible else 0 end;
  elsif source_name in ('aiGrade','aiSplitGrade') then return least(greatest(coalesce((p_answers->'aiGrades'->p_question_id->>'score')::numeric,0),0),possible);
  elsif source_name='mathMultiPart' then
    details := math_part_scores(p_question_id,p_answer_key,p_answers);
    if p_answer_key->>'scoringStrategy'='investigationPlan' then
      select count(distinct key_part.value->>'category'),count(*) into category_count,correct_count from jsonb_array_elements(p_answer_key->'parts') with ordinality key_part(value,ordinality) join jsonb_array_elements(details->'parts') with ordinality scored(value,ordinality) using(ordinality) where coalesce((scored.value->>'correct')::boolean,false);
      return least(case when category_count<5 then category_count else 5+least(2,greatest(0,correct_count-5)) end,possible);
    elsif p_answer_key->>'scoringStrategy'='highestCorrect' then
      select coalesce(max((value->>'possible')::numeric),0) into raw_score from jsonb_array_elements(details->'parts') parts(value) where coalesce((value->>'correct')::boolean,false);
      return least(raw_score,possible);
    elsif p_answer_key ? 'sequenceGroups' then
      raw_score := 0;
      if p_answer_key ? 'markGroups' then
        for group_key in select value from jsonb_array_elements(p_answer_key->'markGroups') loop
          select count(*) into group_correct
          from jsonb_array_elements(details->'parts') scored(value)
          where coalesce((scored.value->>'correct')::boolean,false)
            and scored.value->>'id' in (select value from jsonb_array_elements_text(group_key->'partIds'));
          if group_correct >= (group_key->>'minCorrect')::integer then raw_score := raw_score + (group_key->>'points')::numeric; end if;
        end loop;
      end if;
      for group_key in select value from jsonb_array_elements(p_answer_key->'sequenceGroups') loop
        if spip_sequence_group_matches(coalesce(p_answers->p_question_id, '{}'::jsonb), group_key) then
          raw_score := raw_score + (group_key->>'points')::numeric;
        end if;
      end loop;
      return least(raw_score, possible);
    elsif p_answer_key ? 'markGroups' then
      raw_score := 0;
      for group_key in select value from jsonb_array_elements(p_answer_key->'markGroups') loop
        select count(*) into group_correct
        from jsonb_array_elements(details->'parts') scored(value)
        where coalesce((scored.value->>'correct')::boolean,false)
          and scored.value->>'id' in (select value from jsonb_array_elements_text(group_key->'partIds'));
        if group_correct >= (group_key->>'minCorrect')::integer then raw_score := raw_score + (group_key->>'points')::numeric; end if;
      end loop;
      return least(raw_score, possible);
    elsif p_answer_key ? 'scoreThresholds' then
      select count(*) into correct_count from jsonb_array_elements(details->'parts') parts(value) where coalesce((value->>'correct')::boolean,false);
      select coalesce(max((value->>'points')::numeric),0) into raw_score from jsonb_array_elements(p_answer_key->'scoreThresholds') thresholds(value) where correct_count>=coalesce((value->>'minCorrect')::integer,0);
      return least(raw_score,possible);
    end if;
  elsif source_name='conceptGroups' then details := spip_science_concept_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='geometryConstruction' then details := spip_y8_math_geometry_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='rayDiagram' then
    execute 'select public.ray_diagram_details($1,$2,$3)' into details using p_question_id,p_answer_key,p_answers;
  elsif source_name='diagramAnnotation' then
    if p_answer_key->>'variant'='directionArrow' then
      details := spip_science_direction_arrow_details(p_question_id,p_answer_key,p_answers);
    elsif p_answer_key->>'variant'='doubleArrow' then
      execute 'select public.p6_double_arrow_details($1,$2,$3)' into details using p_question_id,p_answer_key,p_answers;
    else
      execute 'select public.diagram_annotation_details($1,$2,$3)' into details using p_question_id,p_answer_key,p_answers;
    end if;
  elsif source_name='biologicalDrawing' then
    execute 'select public.p6_biological_drawing_details($1,$2,$3)' into details using p_question_id,p_answer_key,p_answers;
  elsif source_name='practicalGraph' then
    execute 'select public.p6_practical_graph_details($1,$2,$3)' into details using p_question_id,p_answer_key,p_answers;
  elsif source_name='virtualMeasurement' then details := spip_science_virtual_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='tallyTable' then details := spip_science_tally_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='histogram' then details := spip_science_histogram_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='dependent' then details := spip_y8_math_dependent_details(p_question_id,p_answer_key,p_answers);
  elsif source_name='connections' then return case when p_response=p_answer_key->>'target' then possible else 0 end;
  elsif source_name in ('textAnswers','rwAnswers') then return case when normalize_answer(p_response) in (select normalize_answer(value) from jsonb_array_elements_text(p_answer_key->'accepted') accepted(value)) then possible else 0 end;
  elsif source_name='choices' then return case when p_response=p_answer_key->>'correct' then possible else 0 end;
  elsif source_name='colours' then return case when lower(p_response)=lower(p_answer_key->>'colour') then possible else 0 end;
  else return 0; end if;
  select coalesce(sum((value->>'score')::numeric),0) into raw_score from jsonb_array_elements(coalesce(details->'parts','[]'::jsonb)) parts(value);
  return least(greatest(raw_score,0),possible);
end;
$$;

create or replace function public.grading_details(p_question_id text, p_answer_key jsonb, p_answers jsonb default '{}'::jsonb)
returns jsonb language plpgsql stable as $$
declare details jsonb;
begin
  if p_answer_key->>'source' in ('aiGrade','aiSplitGrade') then return coalesce(p_answers->'aiGrades'->p_question_id,'{}'::jsonb);
  elsif p_answer_key->>'source'='mathMultiPart' then return math_part_scores(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='conceptGroups' then return spip_science_concept_details(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='geometryConstruction' then return spip_y8_math_geometry_details(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='rayDiagram' then
    execute 'select public.ray_diagram_details($1,$2,$3)' into details using p_question_id,p_answer_key,p_answers;
    return details;
  elsif p_answer_key->>'source'='diagramAnnotation' then
    if p_answer_key->>'variant'='directionArrow' then
      return spip_science_direction_arrow_details(p_question_id,p_answer_key,p_answers);
    elsif p_answer_key->>'variant'='doubleArrow' then
      execute 'select public.p6_double_arrow_details($1,$2,$3)' into details using p_question_id,p_answer_key,p_answers;
    else
      execute 'select public.diagram_annotation_details($1,$2,$3)' into details using p_question_id,p_answer_key,p_answers;
    end if;
    return details;
  elsif p_answer_key->>'source'='biologicalDrawing' then
    execute 'select public.p6_biological_drawing_details($1,$2,$3)' into details using p_question_id,p_answer_key,p_answers;
    return details;
  elsif p_answer_key->>'source'='practicalGraph' then
    execute 'select public.p6_practical_graph_details($1,$2,$3)' into details using p_question_id,p_answer_key,p_answers;
    return details;
  elsif p_answer_key->>'source'='virtualMeasurement' then return spip_science_virtual_details(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='tallyTable' then return spip_science_tally_details(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='histogram' then return spip_science_histogram_details(p_question_id,p_answer_key,p_answers);
  elsif p_answer_key->>'source'='dependent' then return spip_y8_math_dependent_details(p_question_id,p_answer_key,p_answers); end if;
  return '{}'::jsonb;
end;
$$;

create or replace function public.response_display(p_question_id text, p_answer_key jsonb, p_response text)
returns text language plpgsql stable as $$
declare response_json jsonb; part_key jsonb; part_id text; raw_json jsonb; raw_text text; items text[] := array[]::text[];
begin
  if p_response is null or p_response='' then return 'No answer'; end if;
  if p_answer_key->>'source' in ('mathMultiPart','conceptGroups','dependent') then
    response_json := p_response::jsonb;
    if response_json='{}'::jsonb then return 'No answer'; end if;
    if jsonb_typeof(response_json)='string' then return coalesce(response_json #>> '{}','No answer'); end if;
    for part_key in select value from jsonb_array_elements(coalesce(p_answer_key->'parts',p_answer_key->'fields','[]'::jsonb)) loop
      part_id := case when jsonb_typeof(part_key)='string' then part_key #>> '{}' else part_key->>'id' end;
      raw_json := response_json->part_id;
      if raw_json is null then raw_text := ''; elsif jsonb_typeof(raw_json)='array' then select coalesce(string_agg(value,', '),'') into raw_text from jsonb_array_elements_text(raw_json) response(value); else raw_text := response_json->>part_id; end if;
      if coalesce(raw_text,'')<>'' then items := array_append(items,part_id||': '||raw_text); end if;
    end loop;
    if array_length(items,1) is null then select coalesce(string_agg(key||': '||(value #>> '{}'),'; '),'No answer') into raw_text from jsonb_each(response_json); return raw_text; end if;
    return array_to_string(items,'; ');
  elsif p_answer_key->>'source' in ('rayDiagram','diagramAnnotation','geometryConstruction','biologicalDrawing','practicalGraph','virtualMeasurement','tallyTable','histogram') then
    response_json := p_response::jsonb;
    if response_json='{}'::jsonb then return 'No answer'; end if;
    return case p_answer_key->>'source'
      when 'biologicalDrawing' then 'Biological drawing recorded'
      when 'practicalGraph' then 'Graph response recorded'
      when 'virtualMeasurement' then 'Virtual measurements recorded'
      when 'tallyTable' then 'Tally table completed'
      when 'histogram' then 'Histogram completed'
      when 'geometryConstruction' then 'Geometry construction recorded'
      else initcap(coalesce(p_answer_key->>'variant','diagram'))||' annotation recorded' end;
  elsif p_answer_key->>'source'='choices' then return upper(p_response); end if;
  return p_response;
end;
$$;

commit;

-- KS2 Science: generated from the reviewed definition; activate after verification.
insert into public.tests (id,title,subject,level,status,total_points,app_path)
values ('ks2-science-progress-test-1','Key Stage 2 Science Progress Test 1','Science','Key Stage 2','inactive',40,'/tests/ks2-science-progress-test-1/start')
on conflict(id) do update set title=excluded.title,subject=excluded.subject,level=excluded.level,total_points=excluded.total_points,app_path=excluded.app_path;

insert into public.test_questions (id,test_id,part,prompt,answer_key,transcript_ref,points,position) values
('ks2-sci-pt1-1a', 'ks2-science-progress-test-1', 'Section 1', '(a) Which property of the glass bowl allows Tom to see the pond life through it?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-1a","points":1,"status":"official-adapted","display":"Transparent (clear or see-through)","parts":[{"id":"answer","accepted":["transparent"],"points":1}]}'::jsonb, null, 1, 1),
('ks2-sci-pt1-1b', 'ks2-science-progress-test-1', 'Section 1', '(b) Why is the stickleback fish a predator?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-1b","points":1,"status":"official-adapted","display":"It eats other animals.","parts":[{"id":"answer","accepted":["eats_animals"],"points":1}]}'::jsonb, null, 1, 2),
('ks2-sci-pt1-1c', 'ks2-science-progress-test-1', 'Section 1', '(c) Classify each statement about producers as true or false.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-1c","points":1,"status":"official-adapted","display":"Start Food Chain: True; Catch Food: False; Use Sunlight: True","parts":[{"id":"start_food_chain","accepted":["true"],"points":1},{"id":"catch_food","accepted":["false"],"points":1},{"id":"use_sunlight","accepted":["true"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["start_food_chain","catch_food","use_sunlight"],"minCorrect":3,"points":1}]}'::jsonb, null, 1, 3),
('ks2-sci-pt1-1d-i', 'ks2-science-progress-test-1', 'Section 1', '(d)(i) Why can Tom not see the micro-organisms in the pond water with his eyes alone?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-1d-i","points":1,"status":"official-adapted","display":"They are microscopic - too small to see without a microscope.","parts":[{"id":"answer","accepted":["microscopic"],"points":1}]}'::jsonb, null, 1, 4),
('ks2-sci-pt1-1d-ii', 'ks2-science-progress-test-1', 'Section 1', '(d)(ii) Which is one way that some micro-organisms help a pond ecosystem?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-1d-ii","points":1,"status":"official-adapted","display":"They break down waste and recycle it into nutrients.","parts":[{"id":"answer","accepted":["break_down_waste"],"points":1}]}'::jsonb, null, 1, 5),
('ks2-sci-pt1-2a', 'ks2-science-progress-test-1', 'Section 2', '(a) What must the triangle do to produce the sound Paul hears?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-2a","points":1,"status":"official-adapted","display":"Vibrate","parts":[{"id":"answer","accepted":["vibrate"],"points":1}]}'::jsonb, null, 1, 6),
('ks2-sci-pt1-2b', 'ks2-science-progress-test-1', 'Section 2', '(b) Order the triangles from the highest-pitched sound to the lowest-pitched sound.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-2b","points":1,"status":"official-adapted","display":"C, A, B, D","parts":[{"id":"position1","accepted":["C"],"points":1},{"id":"position2","accepted":["A"],"points":1},{"id":"position3","accepted":["B"],"points":1},{"id":"position4","accepted":["D"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["position1","position2","position3","position4"],"minCorrect":4,"points":1}]}'::jsonb, null, 1, 7),
('ks2-sci-pt1-2c', 'ks2-science-progress-test-1', 'Section 2', '(c) Which scientific term describes how high or low a sound is?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-2c","points":1,"status":"official-adapted","display":"Pitch","parts":[{"id":"answer","accepted":["pitch"],"points":1}]}'::jsonb, null, 1, 8),
('ks2-sci-pt1-2d', 'ks2-science-progress-test-1', 'Section 2', '(d) Classify each set of volume readings by how hard the triangle was hit.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-2d","points":1,"status":"official-adapted","display":"Readings 12 15 14: Quite Hard; Readings 8 10 6: Gently; Readings 16 19 21: Very Hard","parts":[{"id":"readings_12_15_14","accepted":["quite_hard"],"points":1},{"id":"readings_8_10_6","accepted":["gently"],"points":1},{"id":"readings_16_19_21","accepted":["very_hard"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["readings_12_15_14","readings_8_10_6","readings_16_19_21"],"minCorrect":3,"points":1}]}'::jsonb, null, 1, 9),
('ks2-sci-pt1-2e', 'ks2-science-progress-test-1', 'Section 2', '(e) Why should Paul repeat the volume measurement three times for each force?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-2e","points":1,"status":"official-adapted","display":"To make the results more reliable and help identify an unusual reading.","parts":[{"id":"answer","accepted":["reliability"],"points":1}]}'::jsonb, null, 1, 10),
('ks2-sci-pt1-2f', 'ks2-science-progress-test-1', 'Section 2', '(f) Why might the three volume readings differ even though Paul tried to hit the triangle gently each time?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-2f","points":1,"status":"official-adapted","display":"It is difficult to apply exactly the same force by hand each time.","parts":[{"id":"answer","accepted":["force_varied"],"points":1}]}'::jsonb, null, 1, 11),
('ks2-sci-pt1-3a', 'ks2-science-progress-test-1', 'Section 3', '(a) What is the most common stem-length group for dandelions in long grass?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-3a","points":1,"status":"official-adapted","display":"15-18 cm","parts":[{"id":"answer","accepted":["15-18"],"points":1}]}'::jsonb, null, 1, 12),
('ks2-sci-pt1-3b', 'ks2-science-progress-test-1', 'Section 3', '(b) Using both rows of the table, how many dandelions had stems of 15 cm or longer?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-3b","points":1,"status":"official-adapted","display":"13","parts":[{"id":"answer","accepted":["13"],"points":1}]}'::jsonb, null, 1, 13),
('ks2-sci-pt1-3c', 'ks2-science-progress-test-1', 'Section 3', '(c) For each prediction, decide whether it is supported by the results table.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-3c","points":1,"status":"official-adapted","display":"Place Affects Length: Supported; More In Short: Not Supported","parts":[{"id":"place_affects_length","accepted":["supported"],"points":1},{"id":"more_in_short","accepted":["not_supported"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["place_affects_length","more_in_short"],"minCorrect":2,"points":1}]}'::jsonb, null, 1, 14),
('ks2-sci-pt1-3d', 'ks2-science-progress-test-1', 'Section 3', '(d) How is a dandelion seed like the one shown usually dispersed?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-3d","points":1,"status":"official-adapted","display":"By the wind","parts":[{"id":"answer","accepted":["wind"],"points":1}]}'::jsonb, null, 1, 15),
('ks2-sci-pt1-3e', 'ks2-science-progress-test-1', 'Section 3', '(e) Which life process includes seed dispersal?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-3e","points":1,"status":"official-adapted","display":"Reproduction","parts":[{"id":"answer","accepted":["reproduction"],"points":1}]}'::jsonb, null, 1, 16),
('ks2-sci-pt1-4a', 'ks2-science-progress-test-1', 'Section 4', '(a) Solids B and C can no longer be seen after they are mixed with water, and each liquid is clear. Which process has occurred?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-4a","points":1,"status":"official-adapted","display":"Dissolving","parts":[{"id":"answer","accepted":["dissolving"],"points":1}]}'::jsonb, null, 1, 17),
('ks2-sci-pt1-4b', 'ks2-science-progress-test-1', 'Section 4', '(b) Which difference explains why solid A stays in the sieve while solid D passes through?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-4b","points":1,"status":"official-adapted","display":"Solid A has larger particles than solid D.","parts":[{"id":"answer","accepted":["larger_particles"],"points":1}]}'::jsonb, null, 1, 18),
('ks2-sci-pt1-4c', 'ks2-science-progress-test-1', 'Section 4', '(c) Which solid undergoes a non-reversible change with vinegar, and which observation is the evidence?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-4c","points":1,"status":"official-adapted","display":"Solid C - the mixture bubbles and fizzes, showing that a gas/new material is made.","parts":[{"id":"answer","accepted":["c_bubbles"],"points":1}]}'::jsonb, null, 1, 19),
('ks2-sci-pt1-4d', 'ks2-science-progress-test-1', 'Section 4', '(d) Match each lettered solid to its name using the observations from all three tables.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-4d","points":2,"status":"official-adapted","display":"A: Coconut; B: Salt; C: Bicarbonate Of Soda; D: Flour","parts":[{"id":"A","accepted":["coconut"],"points":1},{"id":"B","accepted":["salt"],"points":1},{"id":"C","accepted":["bicarbonate_of_soda"],"points":1},{"id":"D","accepted":["flour"],"points":1}],"scoreThresholds":[{"minCorrect":4,"points":2},{"minCorrect":2,"points":1},{"minCorrect":0,"points":0}]}'::jsonb, null, 2, 20),
('ks2-sci-pt1-5a', 'ks2-science-progress-test-1', 'Section 5', '(a) Which is one function of the celery plant''s leaves?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-5a","points":1,"status":"official-adapted","display":"They take in light and make food/new material for growth.","parts":[{"id":"answer","accepted":["make_food"],"points":1}]}'::jsonb, null, 1, 21),
('ks2-sci-pt1-5b', 'ks2-science-progress-test-1', 'Section 5', '(b) In an investigation using identical celery setups but different water temperatures, which variable should Sandeep change?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-5b","points":1,"status":"official-adapted","display":"The temperature of the coloured water","parts":[{"id":"answer","accepted":["temperature"],"points":1}]}'::jsonb, null, 1, 22),
('ks2-sci-pt1-5c', 'ks2-science-progress-test-1', 'Section 5', '(c) Which equipment should Sandeep use to measure how long the red water takes to reach the leaves?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-5c","points":1,"status":"official-adapted","display":"A stopwatch or timer","parts":[{"id":"answer","accepted":["stopwatch"],"points":1}]}'::jsonb, null, 1, 23),
('ks2-sci-pt1-5d', 'ks2-science-progress-test-1', 'Section 5', '(d) Select exactly TWO variables that could be kept the same while the coloured-water temperature is changed.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-5d","points":1,"status":"official-adapted","display":"celery_length; water_amount; glass_size; food_colouring; leaf_area; light","parts":[{"id":"choice1","accepted":["celery_length","water_amount","glass_size","food_colouring","leaf_area","light"],"points":1},{"id":"choice2","accepted":["celery_length","water_amount","glass_size","food_colouring","leaf_area","light"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["choice1","choice2"],"minCorrect":2,"points":1}]}'::jsonb, null, 1, 24),
('ks2-sci-pt1-6a', 'ks2-science-progress-test-1', 'Section 6', '(a) Susie measures Jack''s shadow at 9 am, as shown in the reference picture. On the same sunny day, Jack stands in the same position at midday. Select the picture that shows his shadow at midday.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-6a","points":1,"status":"official-adapted","display":"Top-left picture: a short 0.25 m shadow close to Jack''s feet","parts":[{"id":"answer","accepted":["top_left"],"points":1}]}'::jsonb, null, 1, 25),
('ks2-sci-pt1-6b', 'ks2-science-progress-test-1', 'Section 6', '(b) Why does Jack form a shadow on the ground when sunlight shines on him?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-6b","points":1,"status":"official-adapted","display":"Jack is opaque and blocks the sunlight from reaching part of the ground.","parts":[{"id":"answer","accepted":["blocks_light"],"points":1}]}'::jsonb, null, 1, 26),
('ks2-sci-pt1-6c', 'ks2-science-progress-test-1', 'Section 6', '(c) Which movement in space causes Jack''s shadow to change position during the day?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-6c","points":1,"status":"official-adapted","display":"The Earth rotates on its axis.","parts":[{"id":"answer","accepted":["earth_rotates"],"points":1}]}'::jsonb, null, 1, 27),
('ks2-sci-pt1-6d', 'ks2-science-progress-test-1', 'Section 6', '(d) Why should the class avoid doing the shadow test on a cloudy day?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-6d","points":1,"status":"official-adapted","display":"Jack''s shadow is difficult to see.","parts":[{"id":"answer","accepted":["difficult"],"points":1}]}'::jsonb, null, 1, 28),
('ks2-sci-pt1-6e', 'ks2-science-progress-test-1', 'Section 6', '(e) Classify each statement about shadows as true or false.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-6e","points":2,"status":"official-adapted","display":"Colour: False; Shape: True; Eyes: False; Sun Only: False","parts":[{"id":"colour","accepted":["false"],"points":1},{"id":"shape","accepted":["true"],"points":1},{"id":"eyes","accepted":["false"],"points":1},{"id":"sun_only","accepted":["false"],"points":1}],"scoreThresholds":[{"minCorrect":4,"points":2},{"minCorrect":3,"points":1},{"minCorrect":0,"points":0}]}'::jsonb, null, 2, 29),
('ks2-sci-pt1-7a', 'ks2-science-progress-test-1', 'Section 7', '(a) Which equipment could measure the height of the ramp?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-7a","points":1,"status":"official-adapted","display":"A ruler, metre rule, or tape measure","parts":[{"id":"answer","accepted":["length_tool"],"points":1}]}'::jsonb, null, 1, 30),
('ks2-sci-pt1-7b', 'ks2-science-progress-test-1', 'Section 7', '(b) Classify each variable as something that must stay the same, must be different, or makes no difference.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-7b","points":2,"status":"official-adapted","display":"Surface: Same; Height: Different; Size: Same; Mass: Same","parts":[{"id":"surface","accepted":["same"],"points":1},{"id":"height","accepted":["different"],"points":1},{"id":"size","accepted":["same"],"points":1},{"id":"mass","accepted":["same"],"points":1}],"scoreThresholds":[{"minCorrect":4,"points":2},{"minCorrect":3,"points":1},{"minCorrect":0,"points":0}]}'::jsonb, null, 2, 31),
('ks2-sci-pt1-7c', 'ks2-science-progress-test-1', 'Section 7', '(c) Why is the ramp in photograph C too steep to produce good rolling-distance results?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-7c","points":1,"status":"official-adapted","display":"The marble may drop, bounce, or lose contact instead of rolling smoothly down the ramp.","parts":[{"id":"answer","accepted":["drop_bounce"],"points":1}]}'::jsonb, null, 1, 32),
('ks2-sci-pt1-7d', 'ks2-science-progress-test-1', 'Section 7', '(d) Select the coordinate where the point should be plotted when the ramp height is 0 cm.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-7d","points":1,"status":"official-adapted","display":"(0, 0)","parts":[{"id":"x","accepted":["0"],"points":1},{"id":"y","accepted":["0"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["x","y"],"minCorrect":2,"points":1}]}'::jsonb, null, 1, 33),
('ks2-sci-pt1-8a', 'ks2-science-progress-test-1', 'Section 8', '(a) Classify each candle observation as evidence of a reversible or non-reversible change.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-8a","points":1,"status":"official-adapted","display":"Wax Melts: Reversible; Smoke: Non Reversible","parts":[{"id":"wax_melts","accepted":["reversible"],"points":1},{"id":"smoke","accepted":["non_reversible"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["wax_melts","smoke"],"minCorrect":2,"points":1}]}'::jsonb, null, 1, 34),
('ks2-sci-pt1-8b', 'ks2-science-progress-test-1', 'Section 8', '(b) Complete the relationship: The _____ the candle, the _____ it takes to burn down to 1 cm.', '{"source":"mathMultiPart","id":"ks2-sci-pt1-8b","points":1,"status":"official-adapted","display":"Height: Taller; Time: Longer OR Height: Shorter; Time: Shorter","parts":[{"id":"height","accepted":["taller","shorter"],"points":1},{"id":"time","accepted":["longer","shorter"],"points":1}],"sequenceGroups":[{"id":"alternative-1","partIds":["height","time"],"acceptedSequence":["taller","longer"],"points":1},{"id":"alternative-2","partIds":["height","time"],"acceptedSequence":["shorter","shorter"],"points":1}]}'::jsonb, null, 1, 35),
('ks2-sci-pt1-8c', 'ks2-science-progress-test-1', 'Section 8', '(c) Read the graph: how many minutes did candle C take to burn down to a height of 4 cm?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-8c","points":1,"status":"official-adapted","display":"21–26 minutes (expected reading: 23)","parts":[{"id":"answer","accepted":["23"],"points":1,"numericRange":{"min":21,"max":26}}]}'::jsonb, null, 1, 36),
('ks2-sci-pt1-8d', 'ks2-science-progress-test-1', 'Section 8', '(d) The new candle is thinner than candle C but starts at the same 10 cm height. Each graph shows candle C (dark dashed line) and a prediction for the new candle (blue solid line). Which option best predicts how the new candle will burn down to 1 cm?', '{"source":"mathMultiPart","id":"ks2-sci-pt1-8d","points":1,"status":"official-adapted","display":"Option 1","parts":[{"id":"answer","accepted":["a"],"points":1}]}'::jsonb, null, 1, 37)
on conflict(id) do update set test_id=excluded.test_id,part=excluded.part,prompt=excluded.prompt,answer_key=excluded.answer_key,transcript_ref=excluded.transcript_ref,points=excluded.points,position=excluded.position;

-- KS2 Science Assessment Test: generated keys, initially inactive.
insert into public.tests (id,title,subject,level,status,total_points,app_path)
values ('ks2-science-assessment-test','Key Stage 2 Science Assessment Test','Science','Key Stage 2','inactive',40,'/tests/ks2-science-assessment-test/start')
on conflict(id) do update set title=excluded.title,subject=excluded.subject,level=excluded.level,total_points=excluded.total_points,app_path=excluded.app_path;

insert into public.test_questions (id,test_id,part,prompt,answer_key,transcript_ref,points,position) values
('ks2-sci-assessment-1a', 'ks2-science-assessment-test', 'Section 1', '(a) How do webbed feet help water birds?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-1a","points":1,"status":"official-adapted","display":"They help the bird push against water and swim.","parts":[{"id":"answer","accepted":["swim"],"points":1}]}'::jsonb, null, 1, 1),
('ks2-sci-assessment-1b', 'ks2-science-assessment-test', 'Section 1', '(b) Match each beak shape to the food it is best suited to eating.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-1b","points":1,"status":"official-adapted","display":"Long probing beak: Animals buried deep in mud; Hooked tearing beak: Meat torn from prey; Short strong beak: Small seeds and berries","parts":[{"id":"Long probing beak","accepted":["mud_animals"],"points":1},{"id":"Hooked tearing beak","accepted":["meat"],"points":1},{"id":"Short strong beak","accepted":["seeds"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["Long probing beak","Hooked tearing beak","Short strong beak"],"minCorrect":3,"points":1}]}'::jsonb, null, 1, 2),
('ks2-sci-assessment-1c', 'ks2-science-assessment-test', 'Section 1', '(c) Why does the law stop people taking eggs from wild birds'' nests?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-1c","points":1,"status":"official-adapted","display":"So there are enough birds to reproduce.","parts":[{"id":"answer","accepted":["reproduce"],"points":1}]}'::jsonb, null, 1, 3),
('ks2-sci-assessment-2a', 'ks2-science-assessment-test', 'Section 2', '(a) Which piece of equipment would separate flour from raisins quickly?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-2a","points":1,"status":"official-adapted","display":"Sieve","parts":[{"id":"answer","accepted":["sieve"],"points":1}]}'::jsonb, null, 1, 4),
('ks2-sci-assessment-2b', 'ks2-science-assessment-test', 'Section 2', '(b) Classify the state of each material before and after the change.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-2b","points":1,"status":"official-adapted","display":"Cake mixture before baking: Liquid; Cake after baking: Solid; Butter before melting: Solid; Butter after melting: Liquid; Water before making ice cubes: Liquid; Ice cubes after freezing: Solid","parts":[{"id":"cake_before","accepted":["liquid"],"points":1},{"id":"cake_after","accepted":["solid"],"points":1},{"id":"butter_before","accepted":["solid"],"points":1},{"id":"butter_after","accepted":["liquid"],"points":1},{"id":"ice_before","accepted":["liquid"],"points":1},{"id":"ice_after","accepted":["solid"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["cake_before","cake_after","butter_before","butter_after","ice_before","ice_after"],"minCorrect":6,"points":1}]}'::jsonb, null, 1, 5),
('ks2-sci-assessment-2c', 'ks2-science-assessment-test', 'Section 2', '(c) Classify each kitchen change as reversible or irreversible.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-2c","points":2,"status":"official-adapted","display":"Baking a cake is reversible.: False; Frying eggs is reversible.: False; Dissolving sugar is reversible.: True; Burning birthday candles is reversible.: False; Making ice cubes is reversible.: True","parts":[{"id":"cake","accepted":["false"],"points":1},{"id":"eggs","accepted":["false"],"points":1},{"id":"sugar","accepted":["true"],"points":1},{"id":"candles","accepted":["false"],"points":1},{"id":"ice","accepted":["true"],"points":1}],"scoreThresholds":[{"minCorrect":5,"points":2},{"minCorrect":4,"points":1}]}'::jsonb, null, 2, 6),
('ks2-sci-assessment-2d', 'ks2-science-assessment-test', 'Section 2', '(d) Which scientific process lowers the water level when warm water does not boil?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-2d","points":1,"status":"official-adapted","display":"Evaporation","parts":[{"id":"answer","accepted":["evaporation"],"points":1}]}'::jsonb, null, 1, 7),
('ks2-sci-assessment-2e', 'ks2-science-assessment-test', 'Section 2', '(e) Which property of the window causes water vapour to condense on it?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-2e","points":1,"status":"official-adapted","display":"It is cold.","parts":[{"id":"answer","accepted":["cold"],"points":1}]}'::jsonb, null, 1, 8),
('ks2-sci-assessment-3a', 'ks2-science-assessment-test', 'Section 3', '(a) Use the animal data table to complete all three lookups.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-3a","points":2,"status":"official-adapted","display":"Animal with the fastest average heart rate: Squirrel; Average mass of the cat: 7 kg; Heart rate of the 4 kg animal: 205 bpm","parts":[{"id":"fastest","accepted":["squirrel"],"points":1},{"id":"cat_mass","accepted":["7"],"points":1},{"id":"rabbit_rate","accepted":["205"],"points":1}],"scoreThresholds":[{"minCorrect":3,"points":2},{"minCorrect":2,"points":1}]}'::jsonb, null, 2, 9),
('ks2-sci-assessment-3b', 'ks2-science-assessment-test', 'Section 3', '(b) Which statement best describes the relationship in the table?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-3b","points":1,"status":"official-adapted","display":"The heavier the animal, the slower its average heart rate.","parts":[{"id":"answer","accepted":["inverse"],"points":1}]}'::jsonb, null, 1, 10),
('ks2-sci-assessment-3c', 'ks2-science-assessment-test', 'Section 3', '(c) Predict the heart rate of the 30 kg dog using the table.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-3c","points":1,"status":"official-adapted","display":"71–129 beats per minute","parts":[{"id":"answer","accepted":["100"],"points":1,"numericRange":{"min":71,"max":129}}]}'::jsonb, null, 1, 11),
('ks2-sci-assessment-4a', 'ks2-science-assessment-test', 'Section 4', '(a) Use the branching key to identify seaweeds B, C, and D.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-4a","points":1,"status":"official-adapted","display":"Seaweed B: Gutweed; Seaweed C: Sea lettuce; Seaweed D: Serrated wrack","parts":[{"id":"Seaweed B","accepted":["gutweed"],"points":1},{"id":"Seaweed C","accepted":["lettuce"],"points":1},{"id":"Seaweed D","accepted":["serrated"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["Seaweed B","Seaweed C","Seaweed D"],"minCorrect":3,"points":1}]}'::jsonb, null, 1, 12),
('ks2-sci-assessment-4b', 'ks2-science-assessment-test', 'Section 4', '(b) In which direction does the water''s force act on the gas pocket?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-4b","points":1,"status":"official-adapted","display":"Upwards ↑","parts":[{"id":"answer","accepted":["up"],"points":1}]}'::jsonb, null, 1, 13),
('ks2-sci-assessment-4c', 'ks2-science-assessment-test', 'Section 4', '(c) Which feature-and-explanation pair correctly shows how a tree helps its leaves get sunlight?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-4c","points":1,"status":"official-adapted","display":"Trunk - holds the leaves high above objects that might block light. OR Branches - spread leaves into open spaces where they can receive light.","parts":[{"id":"answer","accepted":["trunk_high","branches_spread"],"points":1}]}'::jsonb, null, 1, 14),
('ks2-sci-assessment-4d', 'ks2-science-assessment-test', 'Section 4', '(d) Select exactly three functions of tree roots.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-4d","points":1,"status":"official-adapted","display":"Water; Anchor; Minerals","parts":[{"id":"choice1","accepted":["water","anchor","minerals"],"points":1},{"id":"choice2","accepted":["water","anchor","minerals"],"points":1},{"id":"choice3","accepted":["water","anchor","minerals"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["choice1","choice2","choice3"],"minCorrect":3,"points":1}]}'::jsonb, null, 1, 15),
('ks2-sci-assessment-5a-i', 'ks2-science-assessment-test', 'Section 5', '(a)(i) Complete both features of a correct circuit diagram for Julia''s bike light.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-5a-i","points":2,"status":"official-adapted","display":"The circuit path should be: A complete closed loop; The symbols should show: One cell, one bulb and one switch","parts":[{"id":"path","accepted":["closed"],"points":1},{"id":"components","accepted":["all"],"points":1}],"scoreThresholds":[{"minCorrect":2,"points":2},{"minCorrect":1,"points":1}]}'::jsonb, null, 2, 16),
('ks2-sci-assessment-5a-ii', 'ks2-science-assessment-test', 'Section 5', '(a)(ii) What should Julia add in series to make the bulb brighter?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-5a-ii","points":1,"status":"official-adapted","display":"Another cell or battery","parts":[{"id":"answer","accepted":["cell"],"points":1}]}'::jsonb, null, 1, 17),
('ks2-sci-assessment-5b', 'ks2-science-assessment-test', 'Section 5', '(b) What happens to the torchlight so Julia sees jacket B better?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-5b","points":1,"status":"official-adapted","display":"Jacket B reflects more light back towards Julia than jacket A.","parts":[{"id":"answer","accepted":["reflects_more"],"points":1}]}'::jsonb, null, 1, 18),
('ks2-sci-assessment-5c', 'ks2-science-assessment-test', 'Section 5', '(c) Complete the path and direction of light that lets the driver see Julia''s bike light.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-5c","points":2,"status":"official-adapted","display":"Diagram A","parts":[{"id":"answer","accepted":["correct"],"points":2}]}'::jsonb, null, 2, 19),
('ks2-sci-assessment-6a', 'ks2-science-assessment-test', 'Section 6', '(a) Which label belongs on the blank line pointing to the shaded tissue that moves the arm bones?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-6a","points":1,"status":"official-adapted","display":"Muscles","parts":[{"id":"answer","accepted":["muscles"],"points":1}]}'::jsonb, null, 1, 20),
('ks2-sci-assessment-6b', 'ks2-science-assessment-test', 'Section 6', '(b) Which action helps humans keep their bones strong?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-6b","points":1,"status":"official-adapted","display":"Exercise regularly and eat a balanced diet with calcium-rich foods.","parts":[{"id":"answer","accepted":["exercise_diet"],"points":1}]}'::jsonb, null, 1, 21),
('ks2-sci-assessment-6c', 'ks2-science-assessment-test', 'Section 6', '(c) Aziz measures around each child''s upper arm when it is straight and bent. Decide whether each step makes the comparison fair.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-6c","points":2,"status":"official-adapted","display":"Everyone should roll up their sleeves.: True; Aziz must measure the arms of lots of children to make the comparison fair.: False; Aziz should measure around every arm in the same place.: True","parts":[{"id":"sleeves","accepted":["true"],"points":1},{"id":"many","accepted":["false"],"points":1},{"id":"same_place","accepted":["true"],"points":1}],"scoreThresholds":[{"minCorrect":3,"points":2},{"minCorrect":2,"points":1}]}'::jsonb, null, 2, 22),
('ks2-sci-assessment-6d', 'ks2-science-assessment-test', 'Section 6', '(d) What does the graph show when the children''s arms are bent?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-6d","points":1,"status":"official-adapted","display":"The distance around the upper arm increases.","parts":[{"id":"answer","accepted":["increase"],"points":1}]}'::jsonb, null, 1, 23),
('ks2-sci-assessment-7a', 'ks2-science-assessment-test', 'Section 7', '(a) Which property should a material have to keep the drink hot?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-7a","points":1,"status":"official-adapted","display":"An insulator","parts":[{"id":"answer","accepted":["insulator"],"points":1}]}'::jsonb, null, 1, 24),
('ks2-sci-assessment-7b', 'ks2-science-assessment-test', 'Section 7', '(b) Enter the temperature result that should be checked again.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-7b","points":1,"status":"official-adapted","display":"25 °C","parts":[{"id":"answer","accepted":["25"],"points":1,"numericRange":{"min":25,"max":25}}]}'::jsonb, null, 1, 25),
('ks2-sci-assessment-7c', 'ks2-science-assessment-test', 'Section 7', '(c) Complete both parts of the conclusion using the results table.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-7c","points":2,"status":"official-adapted","display":"Best material: Bubble wrap; Best supporting evidence: It had the highest final temperature: 50°C","parts":[{"id":"material","accepted":["bubble_wrap"],"points":1},{"id":"evidence","accepted":["highest_final"],"points":1}],"scoreThresholds":[{"minCorrect":2,"points":2},{"minCorrect":1,"points":1}]}'::jsonb, null, 2, 26),
('ks2-sci-assessment-8a', 'ks2-science-assessment-test', 'Section 8', '(a) Sunita compares how quickly different types of seed germinate. Which variable does she deliberately change?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-8a","points":1,"status":"official-adapted","display":"The type of seed","parts":[{"id":"answer","accepted":["seed_type"],"points":1}]}'::jsonb, null, 1, 27),
('ks2-sci-assessment-8b', 'ks2-science-assessment-test', 'Section 8', '(b) Sunita uses separate trays for different seed types. Select exactly two conditions she should keep the same for a fair test.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-8b","points":1,"status":"official-adapted","display":"Soil; Water; Depth; Light; Tray","parts":[{"id":"choice1","accepted":["soil","water","depth","light","tray"],"points":1},{"id":"choice2","accepted":["soil","water","depth","light","tray"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["choice1","choice2"],"minCorrect":2,"points":1}]}'::jsonb, null, 1, 28),
('ks2-sci-assessment-8c', 'ks2-science-assessment-test', 'Section 8', '(c) The root grows first beneath the soil, but Sunita records when the shoot first appears above it. Why?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-8c","points":1,"status":"official-adapted","display":"The first root is under the soil and cannot be seen without disturbing the seed.","parts":[{"id":"answer","accepted":["hidden_root"],"points":1}]}'::jsonb, null, 1, 29),
('ks2-sci-assessment-8d', 'ks2-science-assessment-test', 'Section 8', '(d) Sunita plants five seeds of each type instead of one. Why does this improve the investigation?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-8d","points":1,"status":"official-adapted","display":"It makes the results more reliable and reduces the effect of one seed failing to germinate.","parts":[{"id":"answer","accepted":["reliable"],"points":1}]}'::jsonb, null, 1, 30),
('ks2-sci-assessment-8e', 'ks2-science-assessment-test', 'Section 8', '(e) At which labelled point in the life cycle does germination happen?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-8e","points":1,"status":"official-adapted","display":"B","parts":[{"id":"answer","accepted":["b"],"points":1}]}'::jsonb, null, 1, 31),
('ks2-sci-assessment-9a', 'ks2-science-assessment-test', 'Section 9', '(a) Classify whether each mixture can be separated using a filter.', '{"source":"mathMultiPart","id":"ks2-sci-assessment-9a","points":1,"status":"official-adapted","display":"Soil and water can be separated by a filter.: True; Sand and soil can be separated by a filter.: False; Salt and water can be separated by a filter.: False","parts":[{"id":"soil_water","accepted":["true"],"points":1},{"id":"sand_soil","accepted":["false"],"points":1},{"id":"salt_water","accepted":["false"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["soil_water","sand_soil","salt_water"],"minCorrect":3,"points":1}]}'::jsonb, null, 1, 32),
('ks2-sci-assessment-9b', 'ks2-science-assessment-test', 'Section 9', '(b) Why does an unbroken kitchen-foil filter fail to separate the mixture?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-9b","points":1,"status":"official-adapted","display":"The foil has no pores or holes, so water and the mixture cannot pass through it.","parts":[{"id":"answer","accepted":["no_holes"],"points":1}]}'::jsonb, null, 1, 33),
('ks2-sci-assessment-9c', 'ks2-science-assessment-test', 'Section 9', '(c) How can Jemal recover the sugar from the sugar-and-water solution?', '{"source":"mathMultiPart","id":"ks2-sci-assessment-9c","points":1,"status":"official-adapted","display":"Evaporate the water, leaving the sugar behind.","parts":[{"id":"answer","accepted":["evaporate_water"],"points":1}]}'::jsonb, null, 1, 34)
on conflict(id) do update set test_id=excluded.test_id,part=excluded.part,prompt=excluded.prompt,answer_key=excluded.answer_key,transcript_ref=excluded.transcript_ref,points=excluded.points,position=excluded.position;

-- KS2 Science Progress Test 2 Test: generated keys, initially inactive.
insert into public.tests (id,title,subject,level,status,total_points,app_path)
values ('ks2-science-progress-test-2','Key Stage 2 Science Progress Test 2','Science','Key Stage 2','inactive',22,'/tests/ks2-science-progress-test-2/start')
on conflict(id) do update set title=excluded.title,subject=excluded.subject,level=excluded.level,total_points=excluded.total_points,app_path=excluded.app_path;

insert into public.test_questions (id,test_id,part,prompt,answer_key,transcript_ref,points,position) values
('ks2-sci-pt2-1a', 'ks2-science-progress-test-2', 'Section 1', '(a) Which TWO statements are true about both a dog and a duck?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-1a","points":1,"status":"official-adapted","display":"Move; Breathe","parts":[{"id":"choice1","accepted":["move","breathe"],"points":1},{"id":"choice2","accepted":["move","breathe"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["choice1","choice2"],"minCorrect":2,"points":1}]}'::jsonb, null, 1, 1),
('ks2-sci-pt2-1b-i', 'ks2-science-progress-test-2', 'Section 1', '(b)(i) How are a duck''s feet adapted for swimming?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-1b-i","points":1,"status":"official-adapted","display":"They are webbed and work like paddles.","parts":[{"id":"answer","accepted":["webbed"],"points":1}]}'::jsonb, null, 1, 2),
('ks2-sci-pt2-1b-ii', 'ks2-science-progress-test-2', 'Section 1', '(b)(ii) Why is the female duck hard to see when she is in a nest?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-1b-ii","points":1,"status":"official-adapted","display":"Her brown colouring blends in with the nest.","parts":[{"id":"answer","accepted":["camouflage"],"points":1}]}'::jsonb, null, 1, 3),
('ks2-sci-pt2-1b-iii', 'ks2-science-progress-test-2', 'Section 1', '(b)(iii) Why does the female duck need to stay hidden in her nest?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-1b-iii","points":1,"status":"official-adapted","display":"To protect herself and her eggs or ducklings from predators.","parts":[{"id":"answer","accepted":["predators"],"points":1}]}'::jsonb, null, 1, 4),
('ks2-sci-pt2-1c-i', 'ks2-science-progress-test-2', 'Section 1', '(c)(i) Which feature-and-function pair best explains how the mole is adapted to live underground?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-1c-i","points":1,"status":"official-adapted","display":"Strong front legs and long claws help it dig through soil.","parts":[{"id":"answer","accepted":["claws_dig"],"points":1}]}'::jsonb, null, 1, 5),
('ks2-sci-pt2-1c-ii', 'ks2-science-progress-test-2', 'Section 1', '(c)(ii) Which word cannot be used to describe a mole?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-1c-ii","points":1,"status":"official-adapted","display":"Producer","parts":[{"id":"answer","accepted":["producer"],"points":1}]}'::jsonb, null, 1, 6),
('ks2-sci-pt2-2a', 'ks2-science-progress-test-2', 'Section 2', '(a) Which labelled region shows where the seed develops?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-2a","points":1,"status":"official-adapted","display":"Region C","parts":[{"id":"answer","accepted":["ovary"],"points":1}]}'::jsonb, null, 1, 7),
('ks2-sci-pt2-2b', 'ks2-science-progress-test-2', 'Section 2', '(b) Which piece of equipment should the children use to measure how far the seeds travel?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-2b","points":1,"status":"official-adapted","display":"Tape measure","parts":[{"id":"answer","accepted":["tape_measure"],"points":1}]}'::jsonb, null, 1, 8),
('ks2-sci-pt2-2c', 'ks2-science-progress-test-2', 'Section 2', '(c) Why does using a fan make the seed-dispersal test fairer than blowing with different children''s mouths?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-2c","points":1,"status":"official-adapted","display":"The fan can provide the same blowing force each time.","parts":[{"id":"answer","accepted":["consistent"],"points":1}]}'::jsonb, null, 1, 9),
('ks2-sci-pt2-2d', 'ks2-science-progress-test-2', 'Section 2', '(d) Which features help a wind-dispersed seed fall slowly?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-2d","points":1,"status":"official-adapted","display":"A large surface area and a low mass","parts":[{"id":"answer","accepted":["large_light"],"points":1}]}'::jsonb, null, 1, 10),
('ks2-sci-pt2-2e', 'ks2-science-progress-test-2', 'Section 2', '(e) Which force slows the seeds as they fall?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-2e","points":1,"status":"official-adapted","display":"Air resistance","parts":[{"id":"answer","accepted":["air_resistance"],"points":1}]}'::jsonb, null, 1, 11),
('ks2-sci-pt2-2f', 'ks2-science-progress-test-2', 'Section 2', '(f) Which is another way seeds can be dispersed in nature, apart from wind?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-2f","points":1,"status":"official-adapted","display":"Animals carry seeds on their fur or after eating fruit.","parts":[{"id":"answer","accepted":["animals"],"points":1}]}'::jsonb, null, 1, 12),
('ks2-sci-pt2-3a', 'ks2-science-progress-test-2', 'Section 3', '(a) Apart from water, which TWO things do plants need for healthy growth?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-3a","points":1,"status":"official-adapted","display":"Light; Air; Minerals; Warmth","parts":[{"id":"choice1","accepted":["light","air","minerals","warmth"],"points":1},{"id":"choice2","accepted":["light","air","minerals","warmth"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["choice1","choice2"],"minCorrect":2,"points":1}]}'::jsonb, null, 1, 13),
('ks2-sci-pt2-3b', 'ks2-science-progress-test-2', 'Section 3', '(b) Why might the grass growing under the paper hat look more yellow?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-3b","points":1,"status":"official-adapted","display":"The hat blocks light from reaching the grass.","parts":[{"id":"answer","accepted":["less_light"],"points":1}]}'::jsonb, null, 1, 14),
('ks2-sci-pt2-3c', 'ks2-science-progress-test-2', 'Section 3', '(c) Classify each measuring idea as a good method or a bad method.', '{"source":"mathMultiPart","id":"ks2-sci-pt2-3c","points":1,"status":"official-adapted","display":"Find the average length of several pieces of grass.: Good Method; Measure a different single piece of grass each week.: Bad Method","parts":[{"id":"average","accepted":["good_method"],"points":1},{"id":"different","accepted":["bad_method"],"points":1}],"markGroups":[{"id":"complete-answer","partIds":["average","different"],"minCorrect":2,"points":1}]}'::jsonb, null, 1, 15),
('ks2-sci-pt2-3d', 'ks2-science-progress-test-2', 'Section 3', '(d) Why do water droplets form on the inside of the sealed plastic bag?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-3d","points":1,"status":"official-adapted","display":"Water evaporates from the grass head and condenses on the bag.","parts":[{"id":"answer","accepted":["evap_condense"],"points":1}]}'::jsonb, null, 1, 16),
('ks2-sci-pt2-4a-i', 'ks2-science-progress-test-2', 'Section 4', '(a)(i) What type of scientific statement was Jenner''s idea that people who had cowpox would not catch smallpox?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-4a-i","points":1,"status":"official-adapted","display":"Prediction","parts":[{"id":"answer","accepted":["prediction"],"points":1}]}'::jsonb, null, 1, 17),
('ks2-sci-pt2-4a-ii', 'ks2-science-progress-test-2', 'Section 4', '(a)(ii) In Jenner''s historical experiment, James was infected with cowpox and recovered. Choose what Jenner did next and the evidence that would support his prediction.', '{"source":"mathMultiPart","id":"ks2-sci-pt2-4a-ii","points":2,"status":"official-adapted","display":"Next step: Expose or infect James with smallpox.; Evidence: James does not develop smallpox.","parts":[{"id":"next_step","accepted":["infect_smallpox"],"points":1},{"id":"evidence","accepted":["no_smallpox"],"points":1}]}'::jsonb, null, 2, 18),
('ks2-sci-pt2-4a-iii', 'ks2-science-progress-test-2', 'Section 4', '(a)(iii) Why did Jenner repeat the test with other people?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-4a-iii","points":1,"status":"official-adapted","display":"To collect more evidence and check that the result was reliable.","parts":[{"id":"answer","accepted":["reliable"],"points":1}]}'::jsonb, null, 1, 19),
('ks2-sci-pt2-4b', 'ks2-science-progress-test-2', 'Section 4', '(b) According to the table, how many 30-year-olds died from smallpox?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-4b","points":1,"status":"official-adapted","display":"98","parts":[{"id":"answer","accepted":["98"],"points":1,"numericRange":{"min":98,"max":98}}]}'::jsonb, null, 1, 20),
('ks2-sci-pt2-4c', 'ks2-science-progress-test-2', 'Section 4', '(c) Why can Holly not be sure that younger people were always more likely to die of smallpox?', '{"source":"mathMultiPart","id":"ks2-sci-pt2-4c","points":1,"status":"official-adapted","display":"The data do not follow that pattern at every age: more 20-year-olds died than 10-year-olds, and more 60-year-olds than 50-year-olds.","parts":[{"id":"answer","accepted":["contradiction"],"points":1}]}'::jsonb, null, 1, 21)
on conflict(id) do update set test_id=excluded.test_id,part=excluded.part,prompt=excluded.prompt,answer_key=excluded.answer_key,transcript_ref=excluded.transcript_ref,points=excluded.points,position=excluded.position;

-- Reviewed KS2 English papers: generated keys, initially inactive.
insert into public.tests(id,title,subject,level,status,total_points,app_path) values
('ks2-year-3-english-pre-test','KS2 Year 3 English Pre-Test','English','Key Stage 2 · Year 3','inactive',20,'/tests/ks2-year-3-english-pre-test/start'),
('ks2-year-4-english-pre-test','KS2 Year 4 English Pre-Test','English','Key Stage 2 · Year 4','inactive',25,'/tests/ks2-year-4-english-pre-test/start'),
('ks2-year-4-english-post-test','KS2 Year 4 English Post-Test','English','Key Stage 2 · Year 4','inactive',25,'/tests/ks2-year-4-english-post-test/start'),
('ks2-year-5-english-pre-test','KS2 Year 5 English Pre-Test','English','Key Stage 2 · Year 5','inactive',28,'/tests/ks2-year-5-english-pre-test/start'),
('ks2-year-5-english-post-test','KS2 Year 5 English Post-Test','English','Key Stage 2 · Year 5','inactive',28,'/tests/ks2-year-5-english-post-test/start'),
('ks2-year-6-english-pre-test','KS2 Year 6 English Pre-Test','English','Key Stage 2 · Year 6','inactive',23,'/tests/ks2-year-6-english-pre-test/start'),
('ks2-year-6-english-post-test','KS2 Year 6 English Post-Test','English','Key Stage 2 · Year 6','inactive',23,'/tests/ks2-year-6-english-post-test/start')
on conflict(id) do update set title=excluded.title,subject=excluded.subject,level=excluded.level,total_points=excluded.total_points,app_path=excluded.app_path;

insert into public.test_questions(id,test_id,part,prompt,answer_key,transcript_ref,points,position) values
('ks2-y3-eng-pre-q1','ks2-year-3-english-pre-test','Part I','Write a synonym for the underlined word. The boys were ravenous because they missed breakfast.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q1","points":1,"status":"official-adapted","display":"hungry / starving / famished / very hungry / extremely hungry","parts":[{"id":"answer","accepted":["hungry","starving","famished","very hungry","extremely hungry"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,1),
('ks2-y3-eng-pre-q2','ks2-year-3-english-pre-test','Part I','Write the meaning of the prefix im- in the underlined word. The task seemed impossible.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q2","points":1,"status":"official-adapted","display":"not","parts":[{"id":"answer","accepted":["not"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,2),
('ks2-y3-eng-pre-q3','ks2-year-3-english-pre-test','Part I','Change the underlined adjective to an adverb by adding a suffix. The hungry boy ate his lunch.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q3","points":1,"status":"official-adapted","display":"hungrily","parts":[{"id":"answer","accepted":["hungrily"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,3),
('ks2-y3-eng-pre-q4','ks2-year-3-english-pre-test','Part II','Select the correct homophone. The weather / whether was perfect for a picnic.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q4","points":1,"status":"official-adapted","display":"weather","parts":[{"id":"answer","accepted":["weather"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,4),
('ks2-y3-eng-pre-q5','ks2-year-3-english-pre-test','Part II','Select the misspelled word. The shirt cost fourty dollars because it was satin.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q5","points":1,"status":"official-adapted","display":"fourty","parts":[{"id":"answer","accepted":["fourty"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,5),
('ks2-y3-eng-pre-q6','ks2-year-3-english-pre-test','Part II','Use an apostrophe to write the contraction of will not.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q6","points":1,"status":"official-adapted","display":"won’t","parts":[{"id":"answer","accepted":["won’t"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,6),
('ks2-y3-eng-pre-q7','ks2-year-3-english-pre-test','Part II','Select the correct use of an apostrophe to show singular possession. The horse’s / horses’ stable was in the barn.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q7","points":1,"status":"official-adapted","display":"horse’s","parts":[{"id":"answer","accepted":["horse’s"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,7),
('ks2-y3-eng-pre-q8','ks2-year-3-english-pre-test','Part II','Select the word that is spelled incorrectly and write the correct form.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q8","points":1,"status":"official-adapted","display":"inpossible → impossible","parts":[{"id":"selected","accepted":["inpossible"],"points":1,"normalizer":"englishText"},{"id":"correction","accepted":["impossible"],"points":1,"normalizer":"englishText"}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb,null,1,8),
('ks2-y3-eng-pre-q9','ks2-year-3-english-pre-test','Part III','Select the adjectives. Behind the empty park was a huge field.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q9","points":1,"status":"official-adapted","display":"empty, huge","parts":[{"id":"selected","accepted":["empty","huge"],"points":1,"normalizer":"set"}]}'::jsonb,null,1,9),
('ks2-y3-eng-pre-q10','ks2-year-3-english-pre-test','Part III','Is the underlined word an adjective, verb or noun? The class went on a trip to see a play at the theatre.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q10","points":1,"status":"official-adapted","display":"noun","parts":[{"id":"answer","accepted":["noun"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,10),
('ks2-y3-eng-pre-q11','ks2-year-3-english-pre-test','Part III','Write the three main parts of a story in order.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q11","points":1,"status":"official-adapted","display":"beginning, middle, end","parts":[{"id":"first","accepted":["beginning"],"points":1,"normalizer":"englishText"},{"id":"second","accepted":["middle"],"points":1,"normalizer":"englishText"},{"id":"third","accepted":["end"],"points":1,"normalizer":"englishText"}],"scoreThresholds":[{"minCorrect":3,"points":1}]}'::jsonb,null,1,11),
('ks2-y3-eng-pre-q12','ks2-year-3-english-pre-test','Part IV','Correct the spelling and punctuation mistakes in sentence order. I couldnt carry the heavey box.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q12","points":1,"status":"official-adapted","display":"couldn’t, heavy","parts":[{"id":"first","accepted":["couldn’t"],"points":1,"normalizer":"englishText"},{"id":"second","accepted":["heavy"],"points":1,"normalizer":"englishText"}],"scoreThresholds":[{"minCorrect":2,"points":1}]}'::jsonb,null,1,12),
('ks2-y3-eng-pre-q13','ks2-year-3-english-pre-test','Part IV','Rewrite the sentence and correct the punctuation and capitalization mistakes. The family went to paris on their holiday','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q13","points":1,"status":"official-adapted","display":"The family went to Paris on their holiday.","parts":[{"id":"answer","accepted":["The family went to Paris on their holiday."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,13),
('ks2-y3-eng-pre-q14','ks2-year-3-english-pre-test','Part IV','Write a conjunction that gives the reason. My mom was angry ___ I broke her vase.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q14","points":1,"status":"official-adapted","display":"because / since / as","parts":[{"id":"answer","accepted":["because","since","as"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,14),
('ks2-y3-eng-pre-q15','ks2-year-3-english-pre-test','Part IV','Select the verb. The boys played football in the park.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q15","points":1,"status":"official-adapted","display":"played","parts":[{"id":"answer","accepted":["played"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,15),
('ks2-y3-eng-pre-q16','ks2-year-3-english-pre-test','Part IV','Complete the sentence using has or have. The birds ___ been singing all morning.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q16","points":1,"status":"official-adapted","display":"have","parts":[{"id":"answer","accepted":["have"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,16),
('ks2-y3-eng-pre-q17','ks2-year-3-english-pre-test','Part IV','Select the common noun. He walked along the river.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q17","points":1,"status":"official-adapted","display":"river","parts":[{"id":"answer","accepted":["river"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,17),
('ks2-y3-eng-pre-q18','ks2-year-3-english-pre-test','Part IV','The train entered one end of the tunnel and came out of the other. Complete the sentence with a preposition. The train rushed ___ the tunnel.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q18","points":1,"status":"official-adapted","display":"through","parts":[{"id":"answer","accepted":["through"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,18),
('ks2-y3-eng-pre-q19','ks2-year-3-english-pre-test','Part V','Rewrite the sentence with speech marks to show direct speech. Stop that! shouted Jacob.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q19","points":1,"status":"official-adapted","display":"“Stop that!” shouted Jacob.","parts":[{"id":"answer","accepted":["“Stop that!” shouted Jacob.","‘Stop that!’ shouted Jacob."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,19),
('ks2-y3-eng-pre-q20','ks2-year-3-english-pre-test','Part V','Select where the TWO required commas belong in this list. We bought apples oranges pears and bananas.','{"source":"mathMultiPart","id":"ks2-y3-eng-pre-q20","points":1,"status":"official-adapted","display":"We bought apples, oranges, pears and bananas.","parts":[{"id":"selected","accepted":["apples","oranges"],"points":1,"normalizer":"set"}]}'::jsonb,null,1,20),
('ks2-y4-eng-pre-q1','ks2-year-4-english-pre-test','Part I','Use the prefix inter to make a word and complete the sentence. The Olympics are an ___ competition.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q1","points":1,"status":"official-adapted","display":"international","parts":[{"id":"answer","accepted":["international"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,1),
('ks2-y4-eng-pre-q2','ks2-year-4-english-pre-test','Part I','Add a suffix to turn the verb inform into a noun. Write the new word.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q2","points":1,"status":"official-adapted","display":"information","parts":[{"id":"answer","accepted":["information"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,2),
('ks2-y4-eng-pre-q3','ks2-year-4-english-pre-test','Part I','Choose the correct word. Anna loves the ___ of the waves lapping at her feet.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q3","points":1,"status":"official-adapted","display":"sensation","parts":[{"id":"answer","accepted":["sensation"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,3),
('ks2-y4-eng-pre-q4','ks2-year-4-english-pre-test','Part I','Choose the correct spelling of the verb meaning to take air into and out of the lungs.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q4","points":1,"status":"official-adapted","display":"breathe","parts":[{"id":"answer","accepted":["breathe"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,4),
('ks2-y4-eng-pre-q5','ks2-year-4-english-pre-test','Part I','Write the prefix that makes agree mean the opposite. I ___agree with the plan.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q5","points":1,"status":"official-adapted","display":"dis","parts":[{"id":"answer","accepted":["dis"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,5),
('ks2-y4-eng-pre-q6','ks2-year-4-english-pre-test','Part I','Unscramble pihpayl to complete the sentence with an adverb. The children played ___ in the park.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q6","points":1,"status":"official-adapted","display":"happily","parts":[{"id":"answer","accepted":["happily"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,6),
('ks2-y4-eng-pre-q7','ks2-year-4-english-pre-test','Part I','Add a suffix to turn the verb submit into a noun. Write the new word.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q7","points":1,"status":"official-adapted","display":"submission","parts":[{"id":"answer","accepted":["submission"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,7),
('ks2-y4-eng-pre-q8','ks2-year-4-english-pre-test','Part II','Choose the correct homophone. The dog likes to ___ its bones in the garden.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q8","points":1,"status":"official-adapted","display":"bury","parts":[{"id":"answer","accepted":["bury"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,8),
('ks2-y4-eng-pre-q9','ks2-year-4-english-pre-test','Part II','Use break and brake to complete the blanks. Mom uses the ___ when she is driving to make sure she does not ___ the speed limit.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q9","points":2,"status":"official-adapted","display":"brake / break","parts":[{"id":"blank1","accepted":["brake"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["break"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,9),
('ks2-y4-eng-pre-q10','ks2-year-4-english-pre-test','Part II','Use ei, eigh, or ey to complete the word. Write the whole word. My best friend is ___t years old.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q10","points":1,"status":"official-adapted","display":"eight","parts":[{"id":"answer","accepted":["eight"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,10),
('ks2-y4-eng-pre-q11','ks2-year-4-english-pre-test','Part II','Write the word containing ei, eigh, or ey that starts with N and means a person who lives near your home.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q11","points":1,"status":"official-adapted","display":"neighbor or neighbour","parts":[{"id":"answer","accepted":["neighbor","neighbour"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,11),
('ks2-y4-eng-pre-q12','ks2-year-4-english-pre-test','Part III','A paragraph is a group of ___ about the same main idea.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q12","points":1,"status":"official-adapted","display":"sentences","parts":[{"id":"answer","accepted":["sentences"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,12),
('ks2-y4-eng-pre-q13','ks2-year-4-english-pre-test','Part III','A paragraph should have an introduction, sentences with supporting details and a ___.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q13","points":1,"status":"official-adapted","display":"conclusion","parts":[{"id":"answer","accepted":["conclusion"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,13),
('ks2-y4-eng-pre-q14','ks2-year-4-english-pre-test','Part III','Select the three misspelled or misused words in sentence order. Type the correction for each one. Volcanoes are gaps in the surfice of the earth and when thay erupt hot gass and lava escape.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q14","points":3,"status":"official-adapted","display":"surfice → surface / thay → they / gass → gas","parts":[{"id":"word1","accepted":["surfice"],"points":1,"normalizer":"englishText"},{"id":"correction1","accepted":["surface"],"points":1,"normalizer":"englishText"},{"id":"word2","accepted":["thay"],"points":1,"normalizer":"englishText"},{"id":"correction2","accepted":["they"],"points":1,"normalizer":"englishText"},{"id":"word3","accepted":["gass"],"points":1,"normalizer":"englishText"},{"id":"correction3","accepted":["gas"],"points":1,"normalizer":"englishText"}],"markGroups":[{"id":"pair1","partIds":["word1","correction1"],"minCorrect":2,"points":1},{"id":"pair2","partIds":["word2","correction2"],"minCorrect":2,"points":1},{"id":"pair3","partIds":["word3","correction3"],"minCorrect":2,"points":1}]}'::jsonb,null,3,14),
('ks2-y4-eng-pre-q15','ks2-year-4-english-pre-test','Part IV','Write a conjunction that shows why Dad was angry. Dad was angry ___ our puppy had chewed his shoe.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q15","points":1,"status":"official-adapted","display":"because, since or as","parts":[{"id":"answer","accepted":["because","since","as"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,15),
('ks2-y4-eng-pre-q16','ks2-year-4-english-pre-test','Part IV','Select the determiner that shows a number or amount. There were many people waiting for the bus.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q16","points":1,"status":"official-adapted","display":"many","parts":[{"id":"answer","accepted":["many"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,16),
('ks2-y4-eng-pre-q17','ks2-year-4-english-pre-test','Part IV','Write the pronoun that replaces the underlined words. Ann and I are friends and Ann and I often go shopping together.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q17","points":1,"status":"official-adapted","display":"we","parts":[{"id":"answer","accepted":["we"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,17),
('ks2-y4-eng-pre-q18','ks2-year-4-english-pre-test','Part IV','Rewrite the full sentence with speech marks around the words that were said. Let’s go to the park and play football, suggested David.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q18","points":1,"status":"official-adapted","display":"“Let’s go to the park and play football,” suggested David.","parts":[{"id":"answer","accepted":["“Let’s go to the park and play football,” suggested David.","‘Let’s go to the park and play football,’ suggested David."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,18),
('ks2-y4-eng-pre-q19','ks2-year-4-english-pre-test','Part IV','Choose its or it’s for each blank. The bird sat on ___ eggs because ___ cold outside today.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q19","points":2,"status":"official-adapted","display":"its / it’s","parts":[{"id":"blank1","accepted":["its"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["it’s"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,19),
('ks2-y4-eng-pre-q20','ks2-year-4-english-pre-test','Part IV','One film frightened several girls. Add the two missing apostrophes. Type the corrected forms of films and girls. The films plot was so scary that the girls screams filled the room.','{"source":"mathMultiPart","id":"ks2-y4-eng-pre-q20","points":2,"status":"official-adapted","display":"film’s / girls’","parts":[{"id":"blank1","accepted":["film’s"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["girls’"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,20),
('ks2-y4-eng-post-q1','ks2-year-4-english-post-test','Part I','Use the prefix sub to make a word and complete the sentence. The boys like to ride the ___ to the ball park.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q1","points":1,"status":"official-adapted","display":"subway","parts":[{"id":"answer","accepted":["subway"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,1),
('ks2-y4-eng-post-q2','ks2-year-4-english-post-test','Part I','Add a suffix to turn the adjective possible into an adverb. Write the new word.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q2","points":1,"status":"official-adapted","display":"possibly","parts":[{"id":"answer","accepted":["possibly"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,2),
('ks2-y4-eng-post-q3','ks2-year-4-english-post-test','Part I','Choose the correct word. The party needs more ___ if it is to be a success.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q3","points":1,"status":"official-adapted","display":"preparation","parts":[{"id":"answer","accepted":["preparation"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,3),
('ks2-y4-eng-post-q4','ks2-year-4-english-post-test','Part I','Choose the best exception word. Glass plates and bowls are very easy to ___ when they are dropped.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q4","points":1,"status":"official-adapted","display":"break","parts":[{"id":"answer","accepted":["break"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,4),
('ks2-y4-eng-post-q5','ks2-year-4-english-post-test','Part I','Write the prefix that completes the sentence. Daisy waited ___patiently for the bus.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q5","points":1,"status":"official-adapted","display":"im","parts":[{"id":"answer","accepted":["im"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,5),
('ks2-y4-eng-post-q6','ks2-year-4-english-post-test','Part I','Unscramble mlpiys to complete the sentence with an adverb. This cake is ___ delicious.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q6","points":1,"status":"official-adapted","display":"simply","parts":[{"id":"answer","accepted":["simply"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,6),
('ks2-y4-eng-post-q7','ks2-year-4-english-post-test','Part I','Add a suffix to turn the verb invent into a noun. Write the new word.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q7","points":1,"status":"official-adapted","display":"invention","parts":[{"id":"answer","accepted":["invention"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,7),
('ks2-y4-eng-post-q8','ks2-year-4-english-post-test','Part II','Choose the correct homophone. The child will ___ if you take away his toys.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q8","points":1,"status":"official-adapted","display":"bawl","parts":[{"id":"answer","accepted":["bawl"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,8),
('ks2-y4-eng-post-q9','ks2-year-4-english-post-test','Part II','Use scene and seen to complete the blanks. After the audience had ___ the very last ___ of the play, everyone clapped loudly.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q9","points":2,"status":"official-adapted","display":"seen / scene","parts":[{"id":"blank1","accepted":["seen"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["scene"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,9),
('ks2-y4-eng-post-q10','ks2-year-4-english-post-test','Part II','Use ei, eigh, or ey to complete the word. Write the whole word. The spider crept toward the p___ it had trapped in its web.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q10","points":1,"status":"official-adapted","display":"prey","parts":[{"id":"answer","accepted":["prey"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,10),
('ks2-y4-eng-post-q11','ks2-year-4-english-post-test','Part II','Write the word containing ei, eigh, or ey that starts with S and names what Santa’s reindeer pull.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q11","points":1,"status":"official-adapted","display":"sleigh","parts":[{"id":"answer","accepted":["sleigh"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,11),
('ks2-y4-eng-post-q12','ks2-year-4-english-post-test','Part III','Paragraphs begin with a ___ sentence that tells what the paragraph is about.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q12","points":1,"status":"official-adapted","display":"topic","parts":[{"id":"answer","accepted":["topic"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,12),
('ks2-y4-eng-post-q13','ks2-year-4-english-post-test','Part III','The paragraph that introduces what the whole piece of writing is about is the ___ paragraph.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q13","points":1,"status":"official-adapted","display":"introductory","parts":[{"id":"answer","accepted":["introductory"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,13),
('ks2-y4-eng-post-q14','ks2-year-4-english-post-test','Part III','Select the three misspelled or misused words in sentence order. Type the correction for each one. Most poeple know about volcanoes on this planit, but their are volcanoes in space too.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q14","points":3,"status":"official-adapted","display":"poeple → people / planit → planet / their → there","parts":[{"id":"word1","accepted":["poeple"],"points":1,"normalizer":"englishText"},{"id":"correction1","accepted":["people"],"points":1,"normalizer":"englishText"},{"id":"word2","accepted":["planit"],"points":1,"normalizer":"englishText"},{"id":"correction2","accepted":["planet"],"points":1,"normalizer":"englishText"},{"id":"word3","accepted":["their"],"points":1,"normalizer":"englishText"},{"id":"correction3","accepted":["there"],"points":1,"normalizer":"englishText"}],"markGroups":[{"id":"pair1","partIds":["word1","correction1"],"minCorrect":2,"points":1},{"id":"pair2","partIds":["word2","correction2"],"minCorrect":2,"points":1},{"id":"pair3","partIds":["word3","correction3"],"minCorrect":2,"points":1}]}'::jsonb,null,3,14),
('ks2-y4-eng-post-q15','ks2-year-4-english-post-test','Part IV','Write a conjunction that completes the sentence. I didn’t want to get wet, ___ I took an umbrella because it was raining.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q15","points":1,"status":"official-adapted","display":"so","parts":[{"id":"answer","accepted":["so"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,15),
('ks2-y4-eng-post-q16','ks2-year-4-english-post-test','Part IV','Select the determiner that shows a number or amount. Mom packed some fruit for the picnic.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q16","points":1,"status":"official-adapted","display":"some","parts":[{"id":"answer","accepted":["some"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,16),
('ks2-y4-eng-post-q17','ks2-year-4-english-post-test','Part IV','Write the pronoun that replaces the underlined words. Joe and Luke play chess because Joe and Luke enjoy it.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q17","points":1,"status":"official-adapted","display":"they","parts":[{"id":"answer","accepted":["they"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,17),
('ks2-y4-eng-post-q18','ks2-year-4-english-post-test','Part IV','Rewrite the full sentence with speech marks around the words that were said. Who wants ice cream? asked Dad.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q18","points":1,"status":"official-adapted","display":"“Who wants ice cream?” asked Dad.","parts":[{"id":"answer","accepted":["“Who wants ice cream?” asked Dad.","‘Who wants ice cream?’ asked Dad."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,18),
('ks2-y4-eng-post-q19','ks2-year-4-english-post-test','Part IV','Choose its or it’s for each blank. The park has ___ fireworks show tonight because ___ New Year’s Eve.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q19","points":2,"status":"official-adapted","display":"its / it’s","parts":[{"id":"blank1","accepted":["its"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["it’s"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,19),
('ks2-y4-eng-post-q20','ks2-year-4-english-post-test','Part IV','One TV show amused several girls. Add the two missing apostrophes. Type the corrected forms of shows and girls. The TV shows plot was so funny that the girls laughter filled the room.','{"source":"mathMultiPart","id":"ks2-y4-eng-post-q20","points":2,"status":"official-adapted","display":"show’s / girls’","parts":[{"id":"blank1","accepted":["show’s"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["girls’"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,20),
('ks2-y5-eng-pre-q1','ks2-year-5-english-pre-test','Part I','Write the root word for unlikely, dislike and likely.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q1","points":1,"status":"official-adapted","display":"like","parts":[{"id":"answer","accepted":["like"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,1),
('ks2-y5-eng-pre-q2','ks2-year-5-english-pre-test','Part I','Choose the prefix that makes a word meaning lack of respect: ___respect.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q2","points":1,"status":"official-adapted","display":"dis","parts":[{"id":"answer","accepted":["dis"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,2),
('ks2-y5-eng-pre-q3','ks2-year-5-english-pre-test','Part I','Write the missing prefix in ___scope. The completed word means something used to view very small objects.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q3","points":1,"status":"official-adapted","display":"micro","parts":[{"id":"answer","accepted":["micro"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,3),
('ks2-y5-eng-pre-q4','ks2-year-5-english-pre-test','Part I','Add a suffix to sad to complete the sentence. It was the ___ I had ever felt.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q4","points":1,"status":"official-adapted","display":"saddest","parts":[{"id":"answer","accepted":["saddest"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,4),
('ks2-y5-eng-pre-q5','ks2-year-5-english-pre-test','Part I','Use night and knight to complete the sentence. The brave ___ galloped on his horse through the ___.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q5","points":2,"status":"official-adapted","display":"knight / night","parts":[{"id":"blank1","accepted":["knight"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["night"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,5),
('ks2-y5-eng-pre-q6','ks2-year-5-english-pre-test','Part II','Identify the type of text. Jessica Hill was born 24 October 1865 in Sheffield.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q6","points":1,"status":"official-adapted","display":"biography","parts":[{"id":"answer","accepted":["biography"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,6),
('ks2-y5-eng-pre-q7','ks2-year-5-english-pre-test','Part II','Identify the genre. A story including outer space, time travel and the future.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q7","points":1,"status":"official-adapted","display":"science fiction","parts":[{"id":"answer","accepted":["science fiction"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,7),
('ks2-y5-eng-pre-q8','ks2-year-5-english-pre-test','Part II','What does break mean in this sentence? The children had managed to break the swing.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q8","points":1,"status":"official-adapted","display":"separate into pieces","parts":[{"id":"answer","accepted":["separate into pieces"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,8),
('ks2-y5-eng-pre-q9','ks2-year-5-english-pre-test','Part II','Complete the definitions. Facts are ___ pieces of information and opinions are based on ___ thoughts and feelings.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q9","points":2,"status":"official-adapted","display":"true / personal","parts":[{"id":"blank1","accepted":["true"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["personal"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,9),
('ks2-y5-eng-pre-q10','ks2-year-5-english-pre-test','Part II','Label each clause as fact or opinion. Most dogs have four legs, and they are wonderful pets.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q10","points":2,"status":"official-adapted","display":"fact / opinion","parts":[{"id":"blank1","accepted":["fact"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["opinion"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,10),
('ks2-y5-eng-pre-q11','ks2-year-5-english-pre-test','Part III','Choose the correct prefix for each word.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q11","points":3,"status":"official-adapted","display":"il / ir / in","parts":[{"id":"blank1","accepted":["il"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["ir"],"points":1,"normalizer":"englishText"},{"id":"blank3","accepted":["in"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,3,11),
('ks2-y5-eng-pre-q12','ks2-year-5-english-pre-test','Part III','Choose the missing prefix. Sophie was given ___biotics when she was in the hospital.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q12","points":1,"status":"official-adapted","display":"anti","parts":[{"id":"answer","accepted":["anti"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,12),
('ks2-y5-eng-pre-q13','ks2-year-5-english-pre-test','Part III','Add the suffix -ing to transfer. Write the whole word.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q13","points":1,"status":"official-adapted","display":"transferring","parts":[{"id":"answer","accepted":["transferring"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,13),
('ks2-y5-eng-pre-q14','ks2-year-5-english-pre-test','Part III','Use weary and wary to complete the sentence. You should be ___ of lions when they are ___ and want to sleep.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q14","points":2,"status":"official-adapted","display":"wary / weary","parts":[{"id":"blank1","accepted":["wary"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["weary"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,14),
('ks2-y5-eng-pre-q15','ks2-year-5-english-pre-test','Part IV','Rewrite the dialogue with speech marks. Stop, the teacher shouted. You need to listen to me!','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q15","points":1,"status":"official-adapted","display":"“Stop,” the teacher shouted. “You need to listen to me!”","parts":[{"id":"answer","accepted":["“Stop,” the teacher shouted. “You need to listen to me!”","‘Stop,’ the teacher shouted. ‘You need to listen to me!’"],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,15),
('ks2-y5-eng-pre-q16','ks2-year-5-english-pre-test','Part IV','Select the incorrect word and rewrite the sentence correctly. He were going to the park.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q16","points":2,"status":"official-adapted","display":"were / He was going to the park.","parts":[{"id":"blank1","accepted":["were"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["He was going to the park."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,2,16),
('ks2-y5-eng-pre-q17','ks2-year-5-english-pre-test','Part IV','Select the modal verb. The teacher agreed they could go on the field trip.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q17","points":1,"status":"official-adapted","display":"could","parts":[{"id":"answer","accepted":["could"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,17),
('ks2-y5-eng-pre-q18','ks2-year-5-english-pre-test','Part IV','Choose the relative pronoun. I need someone ___ can look after my cat and dog.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q18","points":1,"status":"official-adapted","display":"who","parts":[{"id":"answer","accepted":["who"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,18),
('ks2-y5-eng-pre-q19','ks2-year-5-english-pre-test','Part IV','Select the adverb and say what it tells us about the verb. The children played happily in the park.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q19","points":2,"status":"official-adapted","display":"happily / how","parts":[{"id":"blank1","accepted":["happily"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["how"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,19),
('ks2-y5-eng-pre-q20','ks2-year-5-english-pre-test','Part IV','Rewrite the sentence with commas to show parenthesis. The girls who were called Freya and Ella played in the tree house.','{"source":"mathMultiPart","id":"ks2-y5-eng-pre-q20","points":1,"status":"official-adapted","display":"The girls, who were called Freya and Ella, played in the tree house.","parts":[{"id":"answer","accepted":["The girls, who were called Freya and Ella, played in the tree house."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,20),
('ks2-y5-eng-post-q1','ks2-year-5-english-post-test','Part I','Write the root word for unreliable, reliable and relying.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q1","points":1,"status":"official-adapted","display":"rely","parts":[{"id":"answer","accepted":["rely"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,1),
('ks2-y5-eng-post-q2','ks2-year-5-english-post-test','Part I','Choose the prefix that completes ___marine.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q2","points":1,"status":"official-adapted","display":"sub","parts":[{"id":"answer","accepted":["sub"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,2),
('ks2-y5-eng-post-q3','ks2-year-5-english-post-test','Part I','Write the missing prefix in ___active. The completed word means not involving physical activity.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q3","points":1,"status":"official-adapted","display":"in","parts":[{"id":"answer","accepted":["in"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,3),
('ks2-y5-eng-post-q4','ks2-year-5-english-post-test','Part I','Add a suffix to merry to complete the sentence. The band ___ played their tunes.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q4","points":1,"status":"official-adapted","display":"merrily","parts":[{"id":"answer","accepted":["merrily"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,4),
('ks2-y5-eng-post-q5','ks2-year-5-english-post-test','Part I','Use lead and led to complete the sentence. The man ___ his horse up the hill to the ___ mine.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q5","points":2,"status":"official-adapted","display":"led / lead","parts":[{"id":"blank1","accepted":["led"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["lead"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,5),
('ks2-y5-eng-post-q6','ks2-year-5-english-post-test','Part II','Identify the type of text. If I had a paintbrush I would paint, / A nice picture of a lovely saint.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q6","points":1,"status":"official-adapted","display":"poetry","parts":[{"id":"answer","accepted":["poetry"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,6),
('ks2-y5-eng-post-q7','ks2-year-5-english-post-test','Part II','Identify the genre. The characters do something exciting, dangerous or fun.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q7","points":1,"status":"official-adapted","display":"adventure","parts":[{"id":"answer","accepted":["adventure"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,7),
('ks2-y5-eng-post-q8','ks2-year-5-english-post-test','Part II','What does break mean in this sentence? It was break time at school.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q8","points":1,"status":"official-adapted","display":"pause during an activity","parts":[{"id":"answer","accepted":["pause during an activity"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,8),
('ks2-y5-eng-post-q9','ks2-year-5-english-post-test','Part II','Complete the definitions. Facts are ___ pieces of information and opinions are based on ___ thoughts and feelings.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q9","points":2,"status":"official-adapted","display":"true / personal","parts":[{"id":"blank1","accepted":["true"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["personal"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,9),
('ks2-y5-eng-post-q10','ks2-year-5-english-post-test','Part II','Label each clause as fact or opinion. Some monkeys live in trees, and they are cute.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q10","points":2,"status":"official-adapted","display":"fact / opinion","parts":[{"id":"blank1","accepted":["fact"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["opinion"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,10),
('ks2-y5-eng-post-q11','ks2-year-5-english-post-test','Part III','Choose the correct prefix for each word.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q11","points":3,"status":"official-adapted","display":"il / ir / in","parts":[{"id":"blank1","accepted":["il"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["ir"],"points":1,"normalizer":"englishText"},{"id":"blank3","accepted":["in"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,3,11),
('ks2-y5-eng-post-q12','ks2-year-5-english-post-test','Part III','Choose the missing prefix. We had to ___merge the sponge into the water.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q12","points":1,"status":"official-adapted","display":"sub","parts":[{"id":"answer","accepted":["sub"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,12),
('ks2-y5-eng-post-q13','ks2-year-5-english-post-test','Part III','Add the suffix -ing to travel. Write the whole word.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q13","points":1,"status":"official-adapted","display":"travelling","parts":[{"id":"answer","accepted":["travelling","traveling"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,13),
('ks2-y5-eng-post-q14','ks2-year-5-english-post-test','Part III','Use passed and past to complete the sentence. In the ___ year my brother ___ his driving test.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q14","points":2,"status":"official-adapted","display":"past / passed","parts":[{"id":"blank1","accepted":["past"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["passed"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,14),
('ks2-y5-eng-post-q15','ks2-year-5-english-post-test','Part IV','Rewrite the dialogue with speech marks. Hazel said, please can I come too?','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q15","points":1,"status":"official-adapted","display":"Hazel said, “Please can I come too?”","parts":[{"id":"answer","accepted":["Hazel said, “Please can I come too?”","Hazel said, ‘Please can I come too?’"],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,15),
('ks2-y5-eng-post-q16','ks2-year-5-english-post-test','Part IV','Select the incorrect word and rewrite the sentence correctly. I are going home now.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q16","points":2,"status":"official-adapted","display":"are / I am going home now.","parts":[{"id":"blank1","accepted":["are"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["I am going home now."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,2,16),
('ks2-y5-eng-post-q17','ks2-year-5-english-post-test','Part IV','Select the modal verb. We must eat healthy food.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q17","points":1,"status":"official-adapted","display":"must","parts":[{"id":"answer","accepted":["must"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,17),
('ks2-y5-eng-post-q18','ks2-year-5-english-post-test','Part IV','Choose the relative pronoun. I have a friend ___ car is very beautiful.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q18","points":1,"status":"official-adapted","display":"whose","parts":[{"id":"answer","accepted":["whose"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,18),
('ks2-y5-eng-post-q19','ks2-year-5-english-post-test','Part IV','Select the adverb and say what it tells us about the verb. Our parents were waiting nearby to meet us.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q19","points":2,"status":"official-adapted","display":"nearby / where","parts":[{"id":"blank1","accepted":["nearby"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["where"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,19),
('ks2-y5-eng-post-q20','ks2-year-5-english-post-test','Part IV','Rewrite the sentence with commas to show parenthesis. The chicken coop which Harry’s dad had built had been at the school for years.','{"source":"mathMultiPart","id":"ks2-y5-eng-post-q20","points":1,"status":"official-adapted","display":"The chicken coop, which Harry’s dad had built, had been at the school for years.","parts":[{"id":"answer","accepted":["The chicken coop, which Harry’s dad had built, had been at the school for years."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,20),
('ks2-y6-eng-pre-q1','ks2-year-6-english-pre-test','Part I','Choose the prefix that completes ___audible, meaning not loud enough to be heard.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q1","points":1,"status":"official-adapted","display":"in","parts":[{"id":"answer","accepted":["in"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,1),
('ks2-y6-eng-pre-q2','ks2-year-6-english-pre-test','Part I','Add a suffix to comfort to complete the sentence. The dog was sitting ___ under the table.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q2","points":1,"status":"official-adapted","display":"comfortably","parts":[{"id":"answer","accepted":["comfortably"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,2),
('ks2-y6-eng-pre-q3','ks2-year-6-english-pre-test','Part I','Which word means to walk in a relaxed, unhurried way?','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q3","points":1,"status":"official-adapted","display":"stroll","parts":[{"id":"answer","accepted":["stroll"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,3),
('ks2-y6-eng-pre-q4','ks2-year-6-english-pre-test','Part I','Choose an antonym for accept.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q4","points":1,"status":"official-adapted","display":"decline","parts":[{"id":"answer","accepted":["decline"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,4),
('ks2-y6-eng-pre-q5','ks2-year-6-english-pre-test','Part I','Is this sentence formal or informal? I am pleased to inform you that you have been selected for the football team.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q5","points":1,"status":"official-adapted","display":"formal","parts":[{"id":"answer","accepted":["formal"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,5),
('ks2-y6-eng-pre-q6','ks2-year-6-english-pre-test','Part II','Which type of poem originated in Japan and has three lines with a set number of syllables?','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q6","points":1,"status":"official-adapted","display":"haiku","parts":[{"id":"answer","accepted":["haiku"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,6),
('ks2-y6-eng-pre-q7','ks2-year-6-english-pre-test','Part II','What do we call a comparison of two things using like or as?','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q7","points":1,"status":"official-adapted","display":"simile","parts":[{"id":"answer","accepted":["simile"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,7),
('ks2-y6-eng-pre-q8','ks2-year-6-english-pre-test','Part II','Identify the type of text. I remember when I was a young child, I had to eat my greens.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q8","points":1,"status":"official-adapted","display":"recounting","parts":[{"id":"answer","accepted":["recounting"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,8),
('ks2-y6-eng-pre-q9','ks2-year-6-english-pre-test','Part II','Use aloud and allowed to complete the sentence. The children were never ___ to talk ___ in the school library.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q9","points":2,"status":"official-adapted","display":"allowed / aloud","parts":[{"id":"blank1","accepted":["allowed"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["aloud"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,9),
('ks2-y6-eng-pre-q10','ks2-year-6-english-pre-test','Part II','Correct the misspellings and rewrite the full sentence. Eye red the hole storey.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q10","points":1,"status":"official-adapted","display":"I read the whole story.","parts":[{"id":"answer","accepted":["I read the whole story."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,10),
('ks2-y6-eng-pre-q11','ks2-year-6-english-pre-test','Part III','Add an apostrophe to the word that needs one. Type only the corrected word. All of the ten kittens paws were dirty.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q11","points":1,"status":"official-adapted","display":"kittens’","parts":[{"id":"answer","accepted":["kittens’"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,11),
('ks2-y6-eng-pre-q12','ks2-year-6-english-pre-test','Part III','Select the word with a silent letter. The ballet teacher was upset.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q12","points":1,"status":"official-adapted","display":"ballet","parts":[{"id":"answer","accepted":["ballet"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,12),
('ks2-y6-eng-pre-q13','ks2-year-6-english-pre-test','Part III','What is a book that gives you words with the same or similar meanings called?','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q13","points":1,"status":"official-adapted","display":"thesaurus","parts":[{"id":"answer","accepted":["thesaurus"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,13),
('ks2-y6-eng-pre-q14','ks2-year-6-english-pre-test','Part III','Select the incorrect verb form and type the correction. I done my homework last night.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q14","points":2,"status":"official-adapted","display":"done / did","parts":[{"id":"blank1","accepted":["done"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["did"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,14),
('ks2-y6-eng-pre-q15','ks2-year-6-english-pre-test','Part III','Select the adverb and say what it tells us. The farmer carefully walked through the muddy field.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q15","points":2,"status":"official-adapted","display":"carefully / how","parts":[{"id":"blank1","accepted":["carefully"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["how"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,15),
('ks2-y6-eng-pre-q16','ks2-year-6-english-pre-test','Part IV','Choose the modal verb that expresses inability in the present. We ___ go fishing today because it is too cold.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q16","points":1,"status":"official-adapted","display":"can’t","parts":[{"id":"answer","accepted":["can’t"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,16),
('ks2-y6-eng-pre-q17','ks2-year-6-english-pre-test','Part IV','Select the three noun phrases. The big boy was wearing his new trainers on the running track.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q17","points":1,"status":"official-adapted","display":"The big boy / his new trainers / the running track","parts":[{"id":"selected","accepted":["The big boy","his new trainers","the running track"],"points":1,"normalizer":"set"}]}'::jsonb,null,1,17),
('ks2-y6-eng-pre-q18','ks2-year-6-english-pre-test','Part IV','Choose the relative pronoun. What is the address of the boy ___ racket you borrowed?','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q18","points":1,"status":"official-adapted","display":"whose","parts":[{"id":"answer","accepted":["whose"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,18),
('ks2-y6-eng-pre-q19','ks2-year-6-english-pre-test','Part IV','Rewrite the sentence with commas around the extra information. The thief who was sneaking around outside decided not to break in.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q19","points":1,"status":"official-adapted","display":"The thief, who was sneaking around outside, decided not to break in.","parts":[{"id":"answer","accepted":["The thief, who was sneaking around outside, decided not to break in."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,19),
('ks2-y6-eng-pre-q20','ks2-year-6-english-pre-test','Part IV','Rewrite the sentence with a semicolon in the correct place. We are selling our house we want someone to buy it soon.','{"source":"mathMultiPart","id":"ks2-y6-eng-pre-q20","points":1,"status":"official-adapted","display":"We are selling our house; we want someone to buy it soon.","parts":[{"id":"answer","accepted":["We are selling our house; we want someone to buy it soon."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,20),
('ks2-y6-eng-post-q1','ks2-year-6-english-post-test','Part I','Choose the prefix that completes ___appear, meaning to cease to be visible.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q1","points":1,"status":"official-adapted","display":"dis","parts":[{"id":"answer","accepted":["dis"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,1),
('ks2-y6-eng-post-q2','ks2-year-6-english-post-test','Part I','Add a suffix to refer to complete the sentence. The teacher ___ the pupil to the headmaster.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q2","points":1,"status":"official-adapted","display":"referred","parts":[{"id":"answer","accepted":["referred"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,2),
('ks2-y6-eng-post-q3','ks2-year-6-english-post-test','Part I','Choose a synonym for leave.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q3","points":1,"status":"official-adapted","display":"depart","parts":[{"id":"answer","accepted":["depart"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,3),
('ks2-y6-eng-post-q4','ks2-year-6-english-post-test','Part I','Choose an antonym for cheap.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q4","points":1,"status":"official-adapted","display":"expensive","parts":[{"id":"answer","accepted":["expensive"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,4),
('ks2-y6-eng-post-q5','ks2-year-6-english-post-test','Part I','Is this sentence formal or informal? Hi! I’m writing to let you know you’re on the football team.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q5","points":1,"status":"official-adapted","display":"informal","parts":[{"id":"answer","accepted":["informal"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,5),
('ks2-y6-eng-post-q6','ks2-year-6-english-post-test','Part II','Which type of poem makes little sense but can sound interesting or funny?','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q6","points":1,"status":"official-adapted","display":"nonsense","parts":[{"id":"answer","accepted":["nonsense"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,6),
('ks2-y6-eng-post-q7','ks2-year-6-english-post-test','Part II','What is the repetition of the same sound at the beginning of nearby words called?','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q7","points":1,"status":"official-adapted","display":"alliteration","parts":[{"id":"answer","accepted":["alliteration"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,7),
('ks2-y6-eng-post-q8','ks2-year-6-english-post-test','Part II','Identify the type of text. There were green peas and yellow peppers set out around the chicken and rice.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q8","points":1,"status":"official-adapted","display":"descriptive","parts":[{"id":"answer","accepted":["descriptive"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,8),
('ks2-y6-eng-post-q9','ks2-year-6-english-post-test','Part II','Use site and sight to complete the sentence. I enjoyed the ___ of watching the workers on the construction ___.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q9","points":2,"status":"official-adapted","display":"sight / site","parts":[{"id":"blank1","accepted":["sight"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["site"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,9),
('ks2-y6-eng-post-q10','ks2-year-6-english-post-test','Part II','Correct the misspellings and rewrite the full sentence. Eye threw the bawl over their.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q10","points":1,"status":"official-adapted","display":"I threw the ball over there.","parts":[{"id":"answer","accepted":["I threw the ball over there."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,10),
('ks2-y6-eng-post-q11','ks2-year-6-english-post-test','Part III','Add an apostrophe to the word that needs one. Type only the corrected word. The two teams match was on Friday.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q11","points":1,"status":"official-adapted","display":"teams’","parts":[{"id":"answer","accepted":["teams’"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,11),
('ks2-y6-eng-post-q12','ks2-year-6-english-post-test','Part III','Select the word with a silent letter. The gnome crept into the clearing.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q12","points":1,"status":"official-adapted","display":"gnome","parts":[{"id":"answer","accepted":["gnome"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,12),
('ks2-y6-eng-post-q13','ks2-year-6-english-post-test','Part III','What is a book that tells you what a word means called?','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q13","points":1,"status":"official-adapted","display":"dictionary","parts":[{"id":"answer","accepted":["dictionary"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,13),
('ks2-y6-eng-post-q14','ks2-year-6-english-post-test','Part III','Select the incorrect verb form and type the correction. The doors is open today.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q14","points":2,"status":"official-adapted","display":"is / are","parts":[{"id":"blank1","accepted":["is"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["are"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,14),
('ks2-y6-eng-post-q15','ks2-year-6-english-post-test','Part III','Select the adverbial phrase and say what it tells us. The teacher calls the roll at the beginning of the class.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q15","points":2,"status":"official-adapted","display":"at the beginning of the class / when","parts":[{"id":"blank1","accepted":["at the beginning of the class"],"points":1,"normalizer":"englishText"},{"id":"blank2","accepted":["when"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,2,15),
('ks2-y6-eng-post-q16','ks2-year-6-english-post-test','Part IV','Choose the modal verb that expresses inability in the past. Yesterday they ___ find the car keys in the usual places.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q16","points":1,"status":"official-adapted","display":"couldn’t","parts":[{"id":"answer","accepted":["couldn’t"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,16),
('ks2-y6-eng-post-q17','ks2-year-6-english-post-test','Part IV','Select the subject noun phrase and the noun phrase after is. The best defence against sunburn is a strong lotion.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q17","points":1,"status":"official-adapted","display":"The best defence against sunburn / a strong lotion","parts":[{"id":"selected","accepted":["The best defence against sunburn","a strong lotion"],"points":1,"normalizer":"set"}]}'::jsonb,null,1,17),
('ks2-y6-eng-post-q18','ks2-year-6-english-post-test','Part IV','Choose the word that introduces the relative clause. A cinema is a building ___ people go to see films.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q18","points":1,"status":"official-adapted","display":"where","parts":[{"id":"answer","accepted":["where"],"points":1,"normalizer":"englishText"}]}'::jsonb,null,1,18),
('ks2-y6-eng-post-q19','ks2-year-6-english-post-test','Part IV','Rewrite the sentence with commas around the extra information. Mr. Smith the butcher packaged up the meat we had ordered.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q19","points":1,"status":"official-adapted","display":"Mr. Smith, the butcher, packaged up the meat we had ordered.","parts":[{"id":"answer","accepted":["Mr. Smith, the butcher, packaged up the meat we had ordered.","Mr Smith, the butcher, packaged up the meat we had ordered."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,19),
('ks2-y6-eng-post-q20','ks2-year-6-english-post-test','Part IV','Rewrite the sentence with a semicolon in the correct place. Andy owned a cat, a dog and a pony he kept them in a wooden house.','{"source":"mathMultiPart","id":"ks2-y6-eng-post-q20","points":1,"status":"official-adapted","display":"Andy owned a cat, a dog and a pony; he kept them in a wooden house.","parts":[{"id":"answer","accepted":["Andy owned a cat, a dog and a pony; he kept them in a wooden house.","Andy owned a cat, a dog, and a pony; he kept them in a wooden house."],"points":1,"normalizer":"englishExact"}]}'::jsonb,null,1,20)
on conflict(id) do update set test_id=excluded.test_id,part=excluded.part,prompt=excluded.prompt,answer_key=excluded.answer_key,transcript_ref=excluded.transcript_ref,points=excluded.points,position=excluded.position;
