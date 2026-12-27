-- seed.sql - sample banking-style data for the drill: customers, accounts and payments.
-- Includes NULLs, quotes, non-ASCII text and numeric precision, so the checksum comparison is meaningful.
CREATE TABLE customers (
    id         bigint PRIMARY KEY,
    full_name  text NOT NULL,
    email      text,
    created_at timestamptz NOT NULL
);
CREATE TABLE accounts (
    id          bigint PRIMARY KEY,
    customer_id bigint NOT NULL REFERENCES customers (id),
    iban        text NOT NULL UNIQUE,
    balance     numeric(14, 2) NOT NULL
);
CREATE TABLE payments (
    id         bigserial PRIMARY KEY,
    account_id bigint NOT NULL REFERENCES accounts (id),
    amount     numeric(14, 2) NOT NULL,
    reference  text,
    paid_at    timestamptz NOT NULL
);

INSERT INTO customers
SELECT g, 'Customer ' || g || CASE WHEN g % 50 = 0 THEN ' O''Neil – Dubaï' ELSE '' END,
       CASE WHEN g % 7 = 0 THEN NULL ELSE 'customer' || g || '@example.com' END,
       timestamptz '2026-01-01 00:00:00+04' + g * interval '17 minutes'
FROM generate_series(1, 2000) AS g;

INSERT INTO accounts
SELECT g, (g % 2000) + 1, 'AE07' || lpad(g::text, 19, '0'), round((g * 37.13)::numeric % 100000, 2)
FROM generate_series(1, 3000) AS g;

INSERT INTO payments (account_id, amount, reference, paid_at)
SELECT (g % 3000) + 1, round(((g * 7.77)::numeric % 5000) + 0.01, 2),
       CASE WHEN g % 11 = 0 THEN NULL ELSE 'INV-' || g END,
       timestamptz '2026-06-01 09:00:00+04' + g * interval '3 minutes'
FROM generate_series(1, 20000) AS g;
