import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const bucket = "wash-ticket-photos";
const batchSize = 500;
const storageBatchSize = 50;
const retentionMilliseconds = 30 * 24 * 60 * 60 * 1000;

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") {
    return Response.json({ error: "Method not allowed" }, { status: 405 });
  }

  const expectedToken = Deno.env.get("TICKET_PHOTO_CLEANUP_TOKEN");
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!expectedToken || !supabaseUrl || !serviceRoleKey) {
    console.error("Ticket photo cleanup is missing required environment secrets.");
    return Response.json(
      { error: "Cleanup is not configured" },
      { status: 500 },
    );
  }
  if (request.headers.get("x-cleanup-token") !== expectedToken) {
    return Response.json({ error: "Unauthorized" }, { status: 401 });
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const cutoff = new Date(Date.now() - retentionMilliseconds).toISOString();
  const { data: photos, error: queryError } = await supabase
    .from("wash_ticket_photos")
    .select("id, storage_path")
    .lt("created_at", cutoff)
    .order("created_at")
    .limit(batchSize);

  if (queryError) {
    console.error("Could not query expired ticket photos:", queryError);
    return Response.json(
      { error: "Could not query expired photos" },
      { status: 500 },
    );
  }

  let deleted = 0;
  const failures: string[] = [];
  const expiredPhotos = photos ?? [];
  for (let offset = 0; offset < expiredPhotos.length; offset += storageBatchSize) {
    const batch = expiredPhotos.slice(offset, offset + storageBatchSize);
    const { error: storageError } = await supabase.storage
      .from(bucket)
      .remove(batch.map((photo) => photo.storage_path));
    if (storageError) {
      console.error("Could not remove an expired photo batch:", storageError);
      failures.push(...batch.map((photo) => photo.id));
      continue;
    }

    const { error: rowError } = await supabase
      .from("wash_ticket_photos")
      .delete()
      .in(
        "id",
        batch.map((photo) => photo.id),
      );
    if (rowError) {
      console.error(
        "Could not remove expired photo metadata batch:",
        rowError,
      );
      failures.push(...batch.map((photo) => photo.id));
      continue;
    }
    deleted += batch.length;
  }

  if (failures.length > 0) {
    return Response.json({ deleted, failed: failures }, { status: 500 });
  }
  return Response.json({ deleted, cutoff });
});
