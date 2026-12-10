begin;

insert into auth.users(id) values
  ('10000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003'),
  ('10000000-0000-4000-8000-000000000004');
insert into public.workspace_members(id,display_name,role) values
  ('10000000-0000-4000-8000-000000000002','Reviewer','reviewer'),
  ('10000000-0000-4000-8000-000000000003','Administrator','admin'),
  ('10000000-0000-4000-8000-000000000004','Master administrator','master_admin');

do $$
declare batch jsonb := '[{"source":"https://www.gov.uk/test-benefit","title":"Synthetic staged program","category":"Test","description":"Synthetic staging fixture for review."}]';
begin
  if public.workspace_import_batch(batch) <> 1 or public.workspace_import_batch(batch) <> 0 then
    raise exception 'Import retries created additional changes';
  end if;
end $$;

set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);

do $$
declare item public.workspace_proposals;
begin
  if (public.workspace_join()).role is distinct from 'user' then raise exception 'Unexpected default role'; end if;
  if (select count(*) from public.workspace_members) <> 1 then raise exception 'Contributor can see other member records'; end if;
  if (public.workspace_update_profile(' Guide Reader ')).display_name is distinct from 'Guide Reader' then raise exception 'Profile name was not saved'; end if;
  insert into public.workspace_saved_programs(program_key) values ('tv-licence'), ('canada-dental');
  insert into public.workspace_saved_programs(program_key) values ('tv-licence') on conflict (member_id, program_key) do nothing;
  if (select count(*) from public.workspace_saved_programs) <> 2 then raise exception 'Duplicate bookmark created'; end if;
  begin
    insert into public.workspace_saved_programs(member_id, program_key)
    values ('10000000-0000-4000-8000-000000000002', 'tv-licence');
    raise sqlstate 'P0004' using message = 'Contributor wrote another member bookmark';
  exception when insufficient_privilege then null;
  end;
  if exists (select 1 from public.workspace_imports) then raise exception 'A reader can see the editorial import queue'; end if;
  begin
    perform public.workspace_claim_import('https://www.gov.uk/test-benefit');
    raise sqlstate 'P0004' using message = 'A reader can draft without opting into contribution';
  exception when raise_exception then null;
  end;
  if (public.workspace_start_contributing()).role is distinct from 'contributor' then raise exception 'Could not opt into contribution'; end if;
  if (public.workspace_start_contributing()).role is distinct from 'contributor' then raise exception 'Opt-in retry did not preserve role'; end if;
  item := public.workspace_claim_import('https://www.gov.uk/test-benefit');
  if item.status is distinct from 'draft' or (select count(*) from public.workspace_imports) <> 0 then raise exception 'Claiming did not stage a private draft'; end if;
  begin
    perform public.workspace_claim_import('https://www.gov.uk/test-benefit');
    raise sqlstate 'P0004' using message = 'Duplicate claim accepted';
  exception when raise_exception then null;
  end;
  begin
    update public.workspace_members set role = 'admin' where id = auth.uid();
    raise exception 'Contributor has direct write access';
  exception when insufficient_privilege then null;
  end;
  item := public.workspace_save(null, null, 'Synthetic housing guide', 'Canada', 'Housing', 'Test Authority',
    'This is a synthetic catalog entry.', 'https://example.gov/test/?path=/eligibility/#section/', 'Synthetic official source evidence.');
  if item.source <> 'https://example.gov/test?path=/eligibility/#section/' then raise exception 'Create changed query or fragment'; end if;
  perform set_config('test.proposal', item.id::text, true);

  begin
    perform public.workspace_transition(item.id, item.version, 'publish', '');
    raise sqlstate 'P0004' using message = 'Contributor published a draft';
  exception when raise_exception then null;
  end;
  item := public.workspace_transition(item.id, item.version, 'submit', '');
  if item.status <> 'submitted' or item.version <> 2 then raise exception 'Submission did not advance'; end if;
end $$;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
do $$
declare item public.workspace_proposals;
begin
  if exists (select 1 from public.workspace_saved_programs) then raise exception 'Reviewer saw another member bookmark'; end if;
  delete from public.workspace_saved_programs where program_key = 'tv-licence';
  if found then raise exception 'Reviewer removed another member bookmark'; end if;
  if exists (select 1 from public.workspace_queue_counts() where status = 'draft') then
    raise exception 'Reviewer can count another member private drafts';
  end if;
  item := public.workspace_save(null, null, 'Synthetic duplicate guide', 'Canada', 'Housing', 'Test Authority',
    'This is a synthetic duplicate source.', 'https://example.gov/test', 'Synthetic duplicate official source evidence.');
  item := public.workspace_transition(item.id, item.version, 'submit', '');
  perform set_config('test.duplicate', item.id::text, true);
  begin
    perform public.workspace_transition(item.id, item.version, 'approve', 'Technical eligibility details verified');
    raise sqlstate 'P0004' using message = 'Reviewer approved their own submission';
  exception when raise_exception then null;
  end;
  item := public.workspace_transition(current_setting('test.proposal')::uuid, 2, 'request_changes', 'Improve source and coverage note.');
  if item.status <> 'changes_requested' then raise exception 'Reviewer could not return a proposal'; end if;
end $$;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
do $$
declare item public.workspace_proposals;
begin
  item := public.workspace_save(current_setting('test.proposal')::uuid, 3, 'Synthetic housing guide revised', 'Canada', 'Housing',
    'Test Authority', 'This is a synthetic catalog entry.', 'https://example.gov/test?path=/eligibility/', 'Revised synthetic source evidence.');
  if item.source <> 'https://example.gov/test?path=/eligibility/' then raise exception 'Update changed query value'; end if;
  item := public.workspace_save(item.id, item.version, 'Synthetic housing guide revised', 'Canada', 'Housing',
    'Test Authority', 'This is a synthetic catalog entry.', 'https://example.gov/test/', 'Revised synthetic source evidence.');
  item := public.workspace_transition(item.id, item.version, 'submit', '');
  if item.version <> 6 or item.source <> 'https://example.gov/test' then raise exception 'Resubmit or source normalization failed'; end if;
end $$;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
do $$
declare item public.workspace_proposals;
begin
  item := public.workspace_transition(current_setting('test.proposal')::uuid, 6, 'approve', 'Reviewed the synthetic source.');
  if item.status <> 'approved' then raise exception 'Independent approval failed'; end if;
  begin
    perform public.workspace_transition(item.id, item.version, 'publish', '');
    raise sqlstate 'P0004' using message = 'Reviewer published without admin permissions';
  exception when raise_exception then null;
  end;
end $$;

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
do $$
declare item public.workspace_proposals;
  duplicate public.workspace_proposals;
begin
  begin
    perform public.workspace_transition(current_setting('test.proposal')::uuid, 6, 'publish', '');
    raise sqlstate 'P0004' using message = 'A stale request succeeded';
  exception when raise_exception then null;
  end;
  if exists (select 1 from public.workspace_live_programs)
    or exists (select 1 from public.workspace_events where action = 'publish') then
    raise exception 'Stale publish created a public listing or event';
  end if;
  item := public.workspace_transition(current_setting('test.proposal')::uuid, 7, 'publish', '');
  if item.status <> 'published' then raise exception 'Admin publish failed'; end if;
  duplicate := public.workspace_transition(current_setting('test.duplicate')::uuid, 2, 'approve', 'Reviewed the duplicate source.');
  begin
    perform public.workspace_transition(duplicate.id, duplicate.version, 'publish', '');
    raise sqlstate 'P0004' using message = 'A duplicate source was published';
  exception when unique_violation then null;
  end;
  duplicate := public.workspace_transition(duplicate.id, duplicate.version, 'request_changes', 'Correct the source before publishing.');
  if duplicate.status <> 'changes_requested' or (select count(*) from public.workspace_live_programs where id = item.id) <> 1 then
    raise exception 'Duplicate could not be returned without affecting the live listing';
  end if;
  begin
    perform public.workspace_set_role(auth.uid(), 'contributor');
    raise sqlstate 'P0004' using message = 'Admin removed own access';
  exception when raise_exception then null;
  end;
  perform public.workspace_set_role('10000000-0000-4000-8000-000000000001', 'reviewer');
  if exists (select 1 from public.workspace_events where action = 'role_change') then
    raise exception 'Ordinary admin could read master admin audit history';
  end if;
  if exists (select 1 from public.workspace_saved_programs) then raise exception 'Admin saw another member bookmark'; end if;
  begin
    perform public.workspace_set_role('10000000-0000-4000-8000-000000000001', 'admin');
    raise sqlstate 'P0004' using message = 'Admin granted administrator access';
  exception when raise_exception then null;
  end;
  begin
    perform public.workspace_set_role('10000000-0000-4000-8000-000000000004', 'contributor');
    raise sqlstate 'P0004' using message = 'Admin removed master administrator access';
  exception when raise_exception then null;
  end;
  if (select count(*) from public.workspace_events where proposal_id = item.id) <> 5 then
    raise exception 'Expected a durable audit record for each transition';
  end if;
end $$;

set local role anon;
do $$
begin
  if (select count(*) from public.workspace_live_programs) <> 1 then raise exception 'Approved publication is not public'; end if;
  begin
    perform 1 from public.workspace_proposals;
    raise exception 'Anonymous user can read submissions';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from public.workspace_saved_programs;
    raise exception 'Anonymous user can read bookmarks';
  exception when insufficient_privilege then null;
  end;
end $$;

set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000004',true);
do $$
begin
  if (public.workspace_join()).role <> 'master_admin' then raise exception 'Master admin role was normalized in the profile'; end if;
  if exists (select 1 from public.workspace_saved_programs) then raise exception 'Master admin saw another member bookmark'; end if;
  perform public.workspace_set_role('10000000-0000-4000-8000-000000000001', 'admin');
  if not exists (select 1 from public.workspace_events where actor_id = auth.uid() and action = 'role_change' and note = 'reviewer → admin') then
    raise exception 'Elevated role change was not audited';
  end if;
  begin
    perform public.workspace_set_role(auth.uid(), 'admin');
    raise sqlstate 'P0004' using message = 'Master admin could change their own role';
  exception when raise_exception then null;
  end;
  perform public.workspace_transition(current_setting('test.proposal')::uuid, 8, 'withdraw', 'Synthetic correction after publication.');
  perform public.workspace_set_role('10000000-0000-4000-8000-000000000002', 'moderator');
  if (public.workspace_bulk_submit('[{"title":"Synthetic bulk scheme","region":"United Kingdom","category":"Housing","authority":"Test Council","description":"Synthetic bulk submission for moderator test.","source":"https://example.gov/bulk-test","evidence":"Synthetic official guidance link for review."}]'::jsonb, true)) <> 1 then
    raise exception 'Bulk submit did not create 1 proposal';
  end if;
end $$;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
do $$
declare bulk_id uuid;
begin
  select id into bulk_id from public.workspace_proposals where title = 'Synthetic bulk scheme';
  if (public.workspace_transition(bulk_id, 1, 'approve', 'Moderator verified synthetic source.')).status is distinct from 'approved' then
    raise exception 'Moderator could not approve submitted proposal';
  end if;
end $$;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
do $$
begin
  if (select count(*) from public.workspace_saved_programs) <> 2 then raise exception 'Bookmarks were lost when the owner changed roles'; end if;
  delete from public.workspace_saved_programs where program_key = 'tv-licence';
  if (select count(*) from public.workspace_saved_programs) <> 1 then raise exception 'Owner could not remove a bookmark'; end if;
end $$;
set local role anon;
do $$
begin
  if exists (select 1 from public.workspace_live_programs) then raise exception 'Withdrawn material is still public'; end if;
end $$;
reset role;
delete from auth.users where id = '10000000-0000-4000-8000-000000000001';
do $$
begin
  if not exists (select 1 from public.workspace_proposals where id = current_setting('test.proposal')::uuid and author_id is null)
    or not exists (select 1 from public.workspace_events where action = 'role_change' and actor_id is null and subject_id is null)
    or not exists (select 1 from public.workspace_events where action = 'submit' and actor_id is null and proposal_id = current_setting('test.proposal')::uuid)
    or exists (select 1 from public.workspace_saved_programs where member_id = '10000000-0000-4000-8000-000000000001') then
    raise exception 'Auth deletion failed to detach editorial identities and remove bookmarks';
  end if;
end $$;

-- In-place revision drafts and atomic updates for published live listings (#170).
insert into auth.users(id) values
  ('20000000-0000-4000-8000-000000000001'),
  ('20000000-0000-4000-8000-000000000002'),
  ('20000000-0000-4000-8000-000000000003'),
  ('20000000-0000-4000-8000-000000000004'),
  ('20000000-0000-4000-8000-000000000005');
insert into public.workspace_members(id,display_name,role) values
  ('20000000-0000-4000-8000-000000000001','Rev Reader','user'),
  ('20000000-0000-4000-8000-000000000002','Rev Author A','contributor'),
  ('20000000-0000-4000-8000-000000000003','Rev Author B','contributor'),
  ('20000000-0000-4000-8000-000000000004','Rev Reviewer','reviewer'),
  ('20000000-0000-4000-8000-000000000005','Rev Admin','admin');

-- Publish an initial live listing and create a saved bookmark referencing its live ID.
set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000002',true);
do $$
declare orig public.workspace_proposals;
begin
  orig := public.workspace_save_spec(
    null, null,
    'Synthetic live benefit', 'United Kingdom', 'Housing', 'Test Authority',
    'Initial live description for revision testing.',
    'https://example.gov/live-revision-test',
    'Initial synthetic official evidence.',
    'live-revision-test',
    '{"resident":{"label":"Live in region?"}}'::jsonb,
    '{"id":"community.live-revision-test","inputs":[{"id":"resident","type":"bool"}]}'::jsonb
  );
  orig := public.workspace_transition(orig.id, orig.version, 'submit', '');
  perform set_config('test.live_orig', orig.id::text, true);
end $$;

select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000004',true);
do $$
declare orig public.workspace_proposals;
begin
  orig := public.workspace_transition(current_setting('test.live_orig')::uuid, 2, 'approve', 'Initial official source verified.');
end $$;

select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000005',true);
do $$
declare orig public.workspace_proposals;
begin
  orig := public.workspace_transition(current_setting('test.live_orig')::uuid, 3, 'publish', '');
  if orig.status <> 'published' then raise exception 'Initial live publication failed'; end if;
end $$;

-- A reader bookmarks the live listing and cannot create revisions.
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000001',true);
do $$
declare live_id uuid := current_setting('test.live_orig')::uuid;
begin
  insert into public.workspace_saved_programs(program_key) values ('published-' || live_id::text);
  begin
    perform public.workspace_save(
      null, null, 'Unauthorized revision', 'United Kingdom', 'Housing', 'Test Authority',
      'Reader must not draft revisions.', 'https://example.gov/live-revision-test',
      'Unauthorized revision evidence.', live_id
    );
    raise sqlstate 'P0004' using message = 'User role created a revision';
  exception when raise_exception then null;
  end;
  begin
    update public.workspace_live_programs set title = 'Tampered' where id = live_id;
    raise exception 'User role had direct write access to live listing';
  exception when insufficient_privilege then null;
  end;
end $$;

-- Author B creates revision R1; Author A creates competing revision R2.
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000003',true);
do $$
declare
  live_id uuid := current_setting('test.live_orig')::uuid;
  r1 public.workspace_proposals;
begin
  -- Cannot create a revision targeting a non-existent or non-live proposal.
  begin
    perform public.workspace_save(
      null, null, 'Bad target', 'United Kingdom', 'Housing', 'Test Authority',
      'Cannot revise an unpublished UUID.', 'https://example.gov/bad-target',
      'Invalid target evidence.', gen_random_uuid()
    );
    raise sqlstate 'P0004' using message = 'Created revision for non-live UUID';
  exception when raise_exception then null;
  end;

  r1 := public.workspace_save_spec(
    null, null,
    'Synthetic live benefit v2', 'United Kingdom', 'Housing', 'Test Authority',
    'Updated live description from revision one.',
    'https://example.gov/live-revision-test',
    'Updated official guidance evidence for revision one.',
    'live-revision-test',
    '{"resident":{"label":"Live in region?"},"age":{"label":"Your age"}}'::jsonb,
    '{"id":"community.live-revision-test","inputs":[{"id":"resident","type":"bool"},{"id":"age","type":"int"}]}'::jsonb,
    live_id
  );
  if r1.revises_live_program_id <> live_id or r1.base_live_version <> 1 or r1.status <> 'draft' then
    raise exception 'Revision R1 metadata mismatch';
  end if;
  -- Cannot retarget an existing revision to another live listing.
  begin
    perform public.workspace_save(
      r1.id, r1.version, r1.title, r1.region, r1.category, r1.authority,
      r1.description, r1.source, r1.evidence, gen_random_uuid()
    );
    raise sqlstate 'P0004' using message = 'Retargeted existing revision';
  exception when raise_exception then null;
  end;
  perform set_config('test.rev_r1', r1.id::text, true);
end $$;

-- Author A cannot read or edit Author B's draft revision, and can draft competing revision R2.
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000002',true);
do $$
declare
  live_id uuid := current_setting('test.live_orig')::uuid;
  r1_id uuid := current_setting('test.rev_r1')::uuid;
  r2 public.workspace_proposals;
begin
  if exists (select 1 from public.workspace_proposals where id = r1_id) then
    raise exception 'Contributor A could read Contributor B draft revision';
  end if;
  begin
    perform public.workspace_save(
      r1_id, 1, 'Hijacked title', 'United Kingdom', 'Housing', 'Test Authority',
      'Hijacked description text here.', 'https://example.gov/live-revision-test',
      'Hijacked evidence text here.'
    );
    raise sqlstate 'P0004' using message = 'Contributor A edited Contributor B revision';
  exception when raise_exception then null;
  end;

  r2 := public.workspace_save(
    null, null,
    'Synthetic live benefit stale', 'United Kingdom', 'Housing', 'Test Authority',
    'Competing stale revision description.',
    'https://example.gov/live-revision-test',
    'Competing revision official evidence.',
    live_id
  );
  if r2.base_live_version <> 1 or r2.slug <> 'live-revision-test' then
    raise exception 'workspace_save did not preserve live listing slug/base_live_version on revision';
  end if;
  r2 := public.workspace_transition(r2.id, r2.version, 'submit', '');
  perform set_config('test.rev_r2', r2.id::text, true);
end $$;

-- Reviewer cannot see R1 while it is a draft.
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000004',true);
do $$
begin
  if exists (select 1 from public.workspace_proposals where id = current_setting('test.rev_r1')::uuid) then
    raise exception 'Reviewer saw another author draft revision';
  end if;
end $$;

-- Author B submits R1, cannot approve own revision; Admin cannot publish unapproved R1.
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000003',true);
do $$
declare r1 public.workspace_proposals;
begin
  select * into r1 from public.workspace_proposals where id = current_setting('test.rev_r1')::uuid;
  r1 := public.workspace_transition(r1.id, r1.version, 'submit', '');
  begin
    perform public.workspace_transition(r1.id, r1.version, 'approve', 'Self-approval must fail.');
    raise sqlstate 'P0004' using message = 'Author approved own revision';
  exception when raise_exception then null;
  end;
end $$;

select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000005',true);
do $$
begin
  begin
    perform public.workspace_transition(current_setting('test.rev_r1')::uuid, 2, 'publish', '');
    raise sqlstate 'P0004' using message = 'Admin published unapproved revision';
  exception when raise_exception then null;
  end;
end $$;

-- Reviewer requests changes on R1, Author B updates and resubmits while live listing stays untouched.
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000004',true);
do $$
declare r1 public.workspace_proposals;
begin
  r1 := public.workspace_transition(current_setting('test.rev_r1')::uuid, 2, 'request_changes', 'Clarify updated description before approval.');
  if r1.status <> 'changes_requested' or r1.version <> 3 then
    raise exception 'Reviewer could not request changes on revision';
  end if;
end $$;

select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000003',true);
do $$
declare r1 public.workspace_proposals;
begin
  r1 := public.workspace_save(
    current_setting('test.rev_r1')::uuid, 3,
    'Synthetic live benefit v2', 'United Kingdom', 'Housing', 'Test Authority',
    'Updated live description from revision one.',
    'https://example.gov/live-revision-test',
    'Clarified official guidance evidence for revision one.'
  );
  if r1.base_live_version <> 1 or r1.revises_live_program_id <> current_setting('test.live_orig')::uuid then
    raise exception 'Editing returned revision lost live target linkage';
  end if;
  r1 := public.workspace_transition(r1.id, r1.version, 'submit', '');
  if r1.version <> 5 then raise exception 'Resubmitting revision did not advance version'; end if;
end $$;

-- Reviewer approves both R1 and R2; original live listing remains unchanged while both are approved.
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000004',true);
do $$
declare
  r1 public.workspace_proposals;
  r2 public.workspace_proposals;
begin
  r1 := public.workspace_transition(current_setting('test.rev_r1')::uuid, 5, 'approve', 'Verified R1 source and updated check.');
  r2 := public.workspace_transition(current_setting('test.rev_r2')::uuid, 2, 'approve', 'Verified R2 source details.');
  begin
    perform public.workspace_transition(r1.id, r1.version, 'publish', '');
    raise sqlstate 'P0004' using message = 'Reviewer published approved revision without admin role';
  exception when raise_exception then null;
  end;
end $$;

set local role anon;
do $$
declare
  live_row public.workspace_live_programs;
begin
  select * into live_row from public.workspace_live_programs where id = current_setting('test.live_orig')::uuid;
  if live_row.title <> 'Synthetic live benefit' or live_row.live_version <> 1 then
    raise exception 'Pending revision altered or hid the live listing before publication';
  end if;
  begin
    perform 1 from public.workspace_proposals;
    raise exception 'Anonymous user can read revisions';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.workspace_save(
      null, null, 'Anon revision', 'United Kingdom', 'Housing', 'Test Authority',
      'Anonymous user cannot save revisions.', 'https://example.gov/live-revision-test',
      'Anonymous evidence.', current_setting('test.live_orig')::uuid
    );
    raise sqlstate 'P0004' using message = 'Anonymous user called workspace_save';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.workspace_transition(current_setting('test.rev_r1')::uuid, 6, 'publish', '');
    raise sqlstate 'P0004' using message = 'Anonymous user called workspace_transition';
  exception when insufficient_privilege then null;
  end;
end $$;

-- Admin publishes R1 atomically, preserving live ID and updating live row; stale R2 and repeated publish fail.
set local role authenticated;
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000005',true);
do $$
declare
  live_id uuid := current_setting('test.live_orig')::uuid;
  r1 public.workspace_proposals;
  live_row public.workspace_live_programs;
begin
  r1 := public.workspace_transition(current_setting('test.rev_r1')::uuid, 6, 'publish', '');
  if r1.status <> 'published' then raise exception 'R1 publish failed'; end if;

  if (select count(*) from public.workspace_live_programs) <> 1 then
    raise exception 'Publishing revision created an extra live row instead of updating in place';
  end if;

  select * into live_row from public.workspace_live_programs where id = live_id;
  if not found or live_row.title <> 'Synthetic live benefit v2'
    or live_row.description <> 'Updated live description from revision one.'
    or live_row.live_version <> 2
    or not (live_row.questions_spec ? 'age') then
    raise exception 'Live listing was not atomically updated in place with preserved ID';
  end if;

  -- Repeated publication with stale or current version must fail.
  begin
    perform public.workspace_transition(r1.id, 6, 'publish', '');
    raise sqlstate 'P0004' using message = 'Repeated publish with stale version succeeded';
  exception when raise_exception then null;
  end;
  begin
    perform public.workspace_transition(r1.id, r1.version, 'publish', '');
    raise sqlstate 'P0004' using message = 'Repeated publish on already-published revision succeeded';
  exception when raise_exception then null;
  end;

  -- Stale competing revision R2 (base_live_version = 1 vs live_version = 2) cannot overwrite R1.
  begin
    perform public.workspace_transition(current_setting('test.rev_r2')::uuid, 3, 'publish', '');
    raise sqlstate 'P0004' using message = 'Stale revision overwrote newer live revision';
  exception when raise_exception then null;
  end;

  -- Verify live listing, stale R2 proposal, and publish events remain untouched after rejected publishes.
  select * into live_row from public.workspace_live_programs where id = live_id;
  if live_row.title <> 'Synthetic live benefit v2' or live_row.live_version <> 2 then
    raise exception 'Failed stale or repeated publish corrupted live listing';
  end if;
  if not exists (
    select 1 from public.workspace_proposals
    where id = current_setting('test.rev_r2')::uuid and status = 'approved' and version = 3
  ) or exists (
    select 1 from public.workspace_events
    where proposal_id = current_setting('test.rev_r2')::uuid and action = 'publish'
  ) then
    raise exception 'Failed stale publish partially mutated R2 proposal or events';
  end if;
end $$;

-- Existing bookmark and search results still resolve the preserved live listing ID with updated content.
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000001',true);
do $$
declare
  live_id uuid := current_setting('test.live_orig')::uuid;
  search_result jsonb;
begin
  if not exists (
    select 1 from public.workspace_saved_programs s
    join public.workspace_live_programs l on s.program_key = 'published-' || l.id::text
    where l.id = live_id and l.title = 'Synthetic live benefit v2'
  ) then
    raise exception 'Existing bookmark no longer links to updated live listing';
  end if;
  search_result := public.search_live_programs(query_input => 'benefit v2');
  if search_result ->> 'total_count' is distinct from '1'
    or (search_result -> 'programs' -> 0 ->> 'id')::uuid is distinct from live_id then
    raise exception 'Search did not return preserved live listing ID with updated content';
  end if;
end $$;

-- A new revision R3 based on live v2 succeeds, and withdrawing the live listing blocks publishing an approved draft R4.
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000003',true);
do $$
declare
  live_id uuid := current_setting('test.live_orig')::uuid;
  r3 public.workspace_proposals;
  r4 public.workspace_proposals;
begin
  r3 := public.workspace_save(
    null, null, 'Synthetic live benefit v3', 'United Kingdom', 'Housing', 'Test Authority',
    'Third version description updating live v2.',
    'https://example.gov/live-revision-test',
    'Official evidence for third revision.',
    live_id
  );
  if r3.base_live_version <> 2 then raise exception 'R3 did not capture live_version 2'; end if;
  r3 := public.workspace_transition(r3.id, r3.version, 'submit', '');
  perform set_config('test.rev_r3', r3.id::text, true);

  r4 := public.workspace_save(
    null, null, 'Synthetic live benefit v4', 'United Kingdom', 'Housing', 'Test Authority',
    'Drafted before withdrawal.', 'https://example.gov/live-revision-test',
    'Official evidence before withdrawal.', live_id
  );
  r4 := public.workspace_transition(r4.id, r4.version, 'submit', '');
  perform set_config('test.rev_r4', r4.id::text, true);
end $$;

select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000004',true);
do $$
begin
  perform public.workspace_transition(current_setting('test.rev_r3')::uuid, 2, 'approve', 'Approved R3 against live v2.');
  perform public.workspace_transition(current_setting('test.rev_r4')::uuid, 2, 'approve', 'Approved R4 before withdrawal.');
end $$;

select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000005',true);
do $$
declare
  live_id uuid := current_setting('test.live_orig')::uuid;
  r3 public.workspace_proposals;
  live_row public.workspace_live_programs;
begin
  r3 := public.workspace_transition(current_setting('test.rev_r3')::uuid, 3, 'publish', '');
  select * into live_row from public.workspace_live_programs where id = live_id;
  if live_row.live_version <> 3 or live_row.title <> 'Synthetic live benefit v3' then
    raise exception 'Sequential revision R3 did not update live listing to v3';
  end if;

  -- Withdrawing via published revision R3 deletes the live listing and marks prior published proposals withdrawn.
  r3 := public.workspace_transition(r3.id, r3.version, 'withdraw', 'Withdrawing live listing after v3.');
  if r3.status <> 'withdrawn' or exists (select 1 from public.workspace_live_programs where id = live_id) then
    raise exception 'Withdraw via published revision did not remove live listing';
  end if;
  if exists (select 1 from public.workspace_proposals where id in (live_id, current_setting('test.rev_r1')::uuid) and status = 'published') then
    raise exception 'Prior published proposals remained marked published after withdrawal';
  end if;

  -- Approved revision R4 whose live listing was withdrawn cannot be published or converted into a new listing.
  begin
    perform public.workspace_transition(current_setting('test.rev_r4')::uuid, 3, 'publish', '');
    raise sqlstate 'P0004' using message = 'Published revision after target live listing was withdrawn';
  exception when raise_exception then null;
  end;
  if exists (select 1 from public.workspace_live_programs)
    or not exists (
      select 1 from public.workspace_proposals
      where id = current_setting('test.rev_r4')::uuid
        and status = 'approved'
        and version = 3
        and revises_live_program_id is null
        and base_live_version = 2
    ) then
    raise exception 'Rejected post-withdrawal publish mutated live table or converted R4 into a new listing';
  end if;

  -- Historical events for withdrawn listing and revisions remain intact.
  if (select count(*) from public.workspace_events where proposal_id = current_setting('test.rev_r3')::uuid) <> 4 then
    raise exception 'Revision R3 audit events were not preserved';
  end if;
end $$;

-- Author B cannot edit or submit a returned revision after its target live listing was withdrawn.
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000004',true);
do $$
declare r4 public.workspace_proposals;
begin
  r4 := public.workspace_transition(current_setting('test.rev_r4')::uuid, 3, 'request_changes', 'Target listing was withdrawn.');
  if r4.status <> 'changes_requested' then raise exception 'Reviewer could not return withdrawn-target revision'; end if;
end $$;
select set_config('request.jwt.claim.sub','20000000-0000-4000-8000-000000000003',true);
do $$
declare r4 public.workspace_proposals;
begin
  select * into r4 from public.workspace_proposals where id = current_setting('test.rev_r4')::uuid;
  begin
    perform public.workspace_save(
      r4.id, r4.version, r4.title, r4.region, r4.category, r4.authority,
      'Attempt to edit after withdrawal.', r4.source, 'Updated evidence after withdrawal.'
    );
    raise sqlstate 'P0004' using message = 'Edited revision after target live listing was withdrawn';
  exception when raise_exception then null;
  end;
  begin
    perform public.workspace_transition(r4.id, r4.version, 'submit', '');
    raise sqlstate 'P0004' using message = 'Submitted revision after target live listing was withdrawn';
  exception when raise_exception then null;
  end;
end $$;
rollback;
