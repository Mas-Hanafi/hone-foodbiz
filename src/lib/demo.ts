export type DemoRoleId = "owner" | "manager" | "cashier";

export type DemoAccount = {
  id: DemoRoleId;
  roleLabel: string;
  name: string;
  email: string;
  summary: string;
  pin?: string;
};

export const DEMO_ACCOUNTS: readonly DemoAccount[] = [
  {
    id: "owner",
    roleLabel: "Pemilik",
    name: "Bu Senja",
    email: "demo@hone-foodbiz.test",
    summary: "Akses penuh: kasir, outlet, katalog, stok, laporan, dan kelola staf.",
    pin: "123456",
  },
  {
    id: "manager",
    roleLabel: "Manajer",
    name: "Raka Pratama",
    email: "manajer@hone-foodbiz.test",
    summary: "Kasir, laporan outlet, stok, katalog, dan persetujuan void/refund.",
    pin: "654321",
  },
  {
    id: "cashier",
    roleLabel: "Kasir",
    name: "Tari Wulandari",
    email: "kasir@hone-foodbiz.test",
    summary: "Layar kasir (diskon maks. 10%), buka/tutup shift, dan riwayat transaksi.",
  },
] as const;

export const DEMO_PASSWORD = "demo-foodbiz";

export function isDemoMode(): boolean {
  return process.env.NEXT_PUBLIC_DEMO_MODE === "true";
}
