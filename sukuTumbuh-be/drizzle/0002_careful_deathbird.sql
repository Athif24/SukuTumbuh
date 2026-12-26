CREATE TYPE "public"."savings_entry_type" AS ENUM('deposit', 'withdraw');--> statement-breakpoint
CREATE TABLE "savings_entries" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"user_id" text NOT NULL,
	"target_id" uuid NOT NULL,
	"type" "savings_entry_type" NOT NULL,
	"amount" bigint NOT NULL,
	"note" text NOT NULL,
	"date" date NOT NULL,
	"created_at" timestamp (3) with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "savings_entries_amount_range" CHECK ("savings_entries"."amount" > 0 AND "savings_entries"."amount" <= 1000000000000),
	CONSTRAINT "savings_entries_note_len" CHECK (char_length("savings_entries"."note") <= 100)
);
--> statement-breakpoint
CREATE TABLE "savings_targets" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"user_id" text NOT NULL,
	"name" text NOT NULL,
	"target_amount" bigint NOT NULL,
	"created_at" timestamp (3) with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "savings_targets_name_len" CHECK (char_length("savings_targets"."name") BETWEEN 1 AND 50),
	CONSTRAINT "savings_targets_amount_range" CHECK ("savings_targets"."target_amount" > 0 AND "savings_targets"."target_amount" <= 1000000000000)
);
--> statement-breakpoint
ALTER TABLE "savings_entries" ADD CONSTRAINT "savings_entries_user_id_users_firebase_uid_fk" FOREIGN KEY ("user_id") REFERENCES "public"."users"("firebase_uid") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "savings_entries" ADD CONSTRAINT "savings_entries_target_id_savings_targets_id_fk" FOREIGN KEY ("target_id") REFERENCES "public"."savings_targets"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "savings_targets" ADD CONSTRAINT "savings_targets_user_id_users_firebase_uid_fk" FOREIGN KEY ("user_id") REFERENCES "public"."users"("firebase_uid") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
CREATE INDEX "savings_entries_user_id_idx" ON "savings_entries" USING btree ("user_id");--> statement-breakpoint
CREATE INDEX "savings_entries_target_id_date_created_at_id_idx" ON "savings_entries" USING btree ("target_id","date","created_at","id");--> statement-breakpoint
CREATE INDEX "savings_targets_user_id_idx" ON "savings_targets" USING btree ("user_id");