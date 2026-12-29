CREATE TABLE "password_reset_attempts" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"email_hash" text NOT NULL,
	"ip_hash" text NOT NULL,
	"created_at" timestamp (3) with time zone DEFAULT now() NOT NULL
);
--> statement-breakpoint
CREATE INDEX "password_reset_attempts_email_created_idx" ON "password_reset_attempts" USING btree ("email_hash","created_at");--> statement-breakpoint
CREATE INDEX "password_reset_attempts_ip_created_idx" ON "password_reset_attempts" USING btree ("ip_hash","created_at");--> statement-breakpoint
CREATE INDEX "password_reset_attempts_created_idx" ON "password_reset_attempts" USING btree ("created_at");