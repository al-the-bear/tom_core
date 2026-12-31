-- tom:expand
-- Record-level grants: whether a role may create or delete a todo item at all.
--
-- `[001]` grades the four item fields; an action on the record as a whole is a
-- resource of its own, graded the same four ways (`full` offers it, `read` and
-- `disabled` show it disabled, `none` hides it). Without these rows nothing
-- graded deleting, so a viewer who may edit no field could still remove any
-- item.
--   owner  — creates and deletes
--   member — creates, cannot delete
--   viewer — neither: no "New todo", and "Delete" shown disabled
INSERT INTO tom_resource_grant (role_name, resource_key, access_level) VALUES
  ('owner',  'todo.item.create', 'full'),
  ('owner',  'todo.item.delete', 'full'),
  ('member', 'todo.item.create', 'full'),
  ('member', 'todo.item.delete', 'none'),
  ('viewer', 'todo.item.create', 'none'),
  ('viewer', 'todo.item.delete', 'disabled')
ON DUPLICATE KEY UPDATE access_level = VALUES(access_level);
