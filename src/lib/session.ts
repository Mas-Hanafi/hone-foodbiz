import "server-only";
import { cache } from "react";
import { redirect } from "next/navigation";
import { createClient } from "./supabase/server";

export type Role = "owner" | "manager" | "cashier";

export const ROLE_LABEL: Record<Role, string> = {
  owner: "Pemilik",
  manager: "Manajer",
  cashier: "Kasir",
};

type MembershipRow = {
  business_id: string;
  outlet_id: string | null;
  role: Role;
  display_name: string;
  businesses: { name: string } | { name: string }[] | null;
};

/** Signed-in user or redirect to /login. getClaims() verifies the JWT, unlike getSession(). */
export const requireUser = cache(async () => {
  const supabase = await createClient();
  const { data } = await supabase.auth.getClaims();
  if (!data?.claims) redirect("/login");
  return {
    supabase,
    userId: data.claims.sub,
    email: typeof data.claims.email === "string" ? data.claims.email : "",
    metaName: String((data.claims.user_metadata as { display_name?: string } | undefined)?.display_name ?? ""),
  };
});

/** User + business + role, or redirect to /onboarding when the user has no business yet. */
export const getContext = cache(async () => {
  const { supabase, userId } = await requireUser();
  const { data, error } = await supabase
    .from("memberships")
    .select("business_id, outlet_id, role, display_name, businesses(name)")
    .eq("user_id", userId)
    .eq("active", true);
  if (error) throw new Error(`memberships: ${error.message}`);
  const rows = (data ?? []) as unknown as MembershipRow[];
  if (rows.length === 0) redirect("/onboarding");

  // Active business context (multi-business schema supported; defaults to primary membership).
  const businessId = rows[0].business_id;
  const mine = rows.filter((r) => r.business_id === businessId);
  const role: Role = mine.some((r) => r.role === "owner")
    ? "owner"
    : mine.some((r) => r.role === "manager")
      ? "manager"
      : "cashier";
  const bizRel = mine[0].businesses;
  const businessName = Array.isArray(bizRel) ? (bizRel[0]?.name ?? "") : (bizRel?.name ?? "");

  return {
    supabase,
    userId,
    businessId,
    businessName,
    role,
    displayName: mine[0].display_name,
  };
});

export type AppContext = Awaited<ReturnType<typeof getContext>>;
