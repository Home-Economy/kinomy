-- Runs once when the data volume is first created.
-- Roles used by the app. Passwords are for local dev only.
CREATE ROLE kinomy_api LOGIN PASSWORD 'kinomy_api' NOINHERIT;
CREATE ROLE kinomy_user NOLOGIN;      -- a signed-in app user; RLS applies
CREATE ROLE kinomy_service NOLOGIN;   -- trusted server code (webhooks, workers)
GRANT kinomy_user, kinomy_service TO kinomy_api;

CREATE DATABASE kinomy_test;
