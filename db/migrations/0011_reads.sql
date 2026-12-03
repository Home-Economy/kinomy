-- 0011 Read functions for the apps: chores, notifications, parent's kids view.

-- Chores to show: active ones plus the last 7 days of finished ones. Kids see
-- open chores and their own; parents see all, plus the templates to manage.
CREATE FUNCTION api.chores(p_family_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_member(p_family_id);
BEGIN
  RETURN jsonb_build_object(
    'ok', true,
    'occurrences', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'occurrence_id', o.id, 'chore_id', o.chore_id, 'title', o.title, 'price_cents', o.price_cents,
        'for_date', o.for_date, 'due_at', o.due_at, 'status', o.status,
        'assignee', internal.member_card(o.assignee_id),
        'has_photo', o.photo_path IS NOT NULL, 'submit_note', o.submit_note, 'review_note', o.review_note,
        'submitted_at', o.submitted_at, 'reviewed_at', o.reviewed_at)
        ORDER BY (o.status = 'submitted') DESC, o.for_date, o.title)
      FROM chore_occurrences o
      WHERE o.family_id = p_family_id
        AND (o.status IN ('open', 'claimed', 'submitted', 'sent_back')
             OR (o.status IN ('approved', 'expired') AND coalesce(o.reviewed_at, o.due_at) > now() - interval '7 days'))
        AND (me.role = 'parent' OR o.assignee_id IS NULL OR o.assignee_id = me.id)), '[]'::jsonb),
    'templates', CASE WHEN me.role = 'parent' THEN coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'chore_id', c.id, 'title', c.title, 'price_cents', c.price_cents, 'repeat', c.repeat,
        'days_of_week', c.days_of_week, 'assignee', internal.member_card(c.assignee_id),
        'due_on', c.due_on, 'due_time', c.due_time) ORDER BY c.created_at)
      FROM chores c WHERE c.family_id = p_family_id AND c.active), '[]'::jsonb)
      ELSE '[]'::jsonb END);
END $$;

-- Stable order for notifications made in the same database transaction.
ALTER TABLE public.notifications ADD COLUMN seq bigint GENERATED ALWAYS AS IDENTITY UNIQUE;
CREATE INDEX notifications_recipient_seq_idx ON public.notifications (recipient_id, seq DESC);

-- The caller's notifications in this family, newest first.
-- Page with p_before_seq = the last item's seq.
CREATE FUNCTION api.notifications(p_family_id uuid, p_before_seq bigint DEFAULT NULL, p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_member(p_family_id);
BEGIN
  RETURN jsonb_build_object('ok', true, 'items', coalesce((
    SELECT jsonb_agg(x.item ORDER BY x.seq DESC) FROM (
      SELECT n.seq, jsonb_build_object(
        'id', n.id, 'seq', n.seq, 'kind', n.kind, 'title', n.title, 'body', n.body, 'data', n.data,
        'created_at', n.created_at, 'read', n.read_at IS NOT NULL) AS item
      FROM notifications n
      WHERE n.recipient_id = me.id AND (p_before_seq IS NULL OR n.seq < p_before_seq)
      ORDER BY n.seq DESC
      LIMIT least(greatest(coalesce(p_limit, 50), 1), 100)) x), '[]'::jsonb));
END $$;

-- Parents: every kid with balances, controls, allowance and PIN status.
CREATE FUNCTION api.kids(p_family_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public AS $$
DECLARE me memberships := internal.require_parent(p_family_id);
BEGIN
  RETURN jsonb_build_object('ok', true, 'kids', coalesce((
    SELECT jsonb_agg(internal.member_card(m.id) || jsonb_build_object(
      'cash_cents', (SELECT balance_cents FROM accounts WHERE membership_id = m.id AND type = 'cash'),
      'savings_cents', (SELECT balance_cents FROM accounts WHERE membership_id = m.id AND type = 'savings'),
      'frozen', m.frozen,
      'daily_send_limit_cents', m.daily_send_limit_cents,
      'sent_today_cents', internal.sent_today_cents(m),
      'has_pin', p.membership_id IS NOT NULL,
      'pin_locked_until', CASE WHEN p.locked_until > now() THEN p.locked_until END,
      'allowance', (SELECT jsonb_build_object('amount_cents', a.amount_cents, 'frequency', a.frequency,
                      'weekday', a.weekday, 'day_of_month', a.day_of_month, 'next_run_on', a.next_run_on)
                    FROM allowances a WHERE a.kid_id = m.id),
      'joined_at', m.created_at) ORDER BY m.display_name)
    FROM memberships m LEFT JOIN member_pins p ON p.membership_id = m.id
    WHERE m.family_id = p_family_id AND m.role = 'kid' AND m.status = 'active'), '[]'::jsonb));
END $$;

GRANT EXECUTE ON FUNCTION api.chores(uuid), api.notifications(uuid, bigint, integer), api.kids(uuid) TO kinomy_user;
