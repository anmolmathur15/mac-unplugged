-- Frozen, synthetic v1 database. Keep independent of the current schema creator.
PRAGMA foreign_keys = ON;
BEGIN;
CREATE TABLE sessions(id TEXT PRIMARY KEY, started_at REAL NOT NULL, ended_at REAL);
CREATE TABLE samples(
    id INTEGER PRIMARY KEY, session_id TEXT REFERENCES sessions(id),
    recorded_at REAL NOT NULL, charge REAL NOT NULL, watts REAL,
    external INTEGER NOT NULL, charging INTEGER NOT NULL, minutes INTEGER,
    cycles INTEGER, capacity_mah INTEGER, temperature_c REAL
);
CREATE INDEX samples_by_session ON samples(session_id, recorded_at, id);
CREATE TABLE process_deltas(
    sample_id INTEGER NOT NULL REFERENCES samples(id), name TEXT NOT NULL,
    joules REAL NOT NULL, PRIMARY KEY(sample_id, name)
);
CREATE TABLE health(day TEXT PRIMARY KEY, capacity REAL NOT NULL);
INSERT INTO sessions VALUES
    ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 1000, 1030),
    ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 2000, NULL);
INSERT INTO samples VALUES
    (1, 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 1000, 70, -8, 0, 0, 180, 90, 5000, 28),
    (2, 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 1030, 69, -4, 0, 0, 179, 90, 5000, 28),
    (3, NULL, 1060, 69, 12, 1, 1, 60, 90, 5000, 29),
    (4, 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 2000, 73, -9, 0, 0, 170, 90, 5000, 30),
    (5, 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 2030, 72, NULL, 0, 0, NULL, 90, 5000, 30);
INSERT INTO process_deltas VALUES (2, 'SyntheticRenderer', 3.25);
INSERT INTO health VALUES ('2026-01-01', 91);
PRAGMA user_version = 1;
COMMIT;
