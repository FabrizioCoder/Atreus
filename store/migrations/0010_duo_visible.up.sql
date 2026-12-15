-- /duo (#78): users who agreed to be suggested as a duo to the servers that follow them.
ALTER TABLE users ADD COLUMN duo_visible boolean NOT NULL DEFAULT false;
