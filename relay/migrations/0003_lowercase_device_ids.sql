-- Device ids used to be base64url, with capitals. Clients put the id in the
-- authority of resource URIs, which URI parsing lowercases, so such a device
-- could not load its conversations. New ids are lowercase hex; lowercase the
-- existing ones. Connect tickets live for seconds and reference the old id,
-- so they are dropped rather than rewritten.
DELETE FROM connect_tickets;
UPDATE devices SET id = lower(id);
