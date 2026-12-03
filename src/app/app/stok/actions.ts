"use server";

import { z } from "zod";
import { dbError, done, fail, id, optionalText, parse } from "@/lib/form";
import { getContext } from "@/lib/session";

const qty = z
  .string()
  .trim()
  .transform((s) => Number(s.replace(",", ".")))
  .pipe(z.number("invalid").min(0, "invalid").max(1_000_000, "invalid"));

const movement = z.object({
  outlet_id: id,
  product_id: id,
  mode: z.enum(["restock", "opname"], "invalid"),
  qty,
  note: optionalText,
});

/** Restock adds the quantity; stock opname records the physical count atomically inside Postgres. */
export async function moveStock(formData: FormData) {
  const input = parse(movement, formData, "/app/stok");
  const back = `/app/stok?outlet=${input.outlet_id}`;
  const ctx = await getContext();
  if (ctx.role === "cashier") fail(back, "forbidden");

  if (input.mode === "opname") {
    const { data, error } = await ctx.supabase.rpc("record_stock_opname", {
      p_outlet_id: input.outlet_id,
      p_product_id: input.product_id,
      p_physical_qty: input.qty,
      p_note: input.note,
    });
    if (error) fail(back, dbError(error));
    if (Number(data ?? 0) === 0) done(back, "stockNoChange");
    done(back, "stockSaved");
  }

  if (input.qty <= 0) fail(back, "invalid");
  const { error } = await ctx.supabase.from("stock_movements").insert({
    business_id: ctx.businessId,
    outlet_id: input.outlet_id,
    product_id: input.product_id,
    qty_delta: input.qty,
    kind: "restock",
    note: input.note,
  });
  if (error) fail(back, dbError(error));
  done(back, "stockSaved");
}
