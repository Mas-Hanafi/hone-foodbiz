import Link from "next/link";
import { signIn, signInDemo } from "@/app/auth/actions";
import { AuthShell } from "@/components/auth-shell";
import { ForgetOfflinePage } from "./forget-offline-page";
import { Submit } from "@/components/submit-button";
import { Field, Notice, flash } from "@/components/ui";
import { DEMO_ACCOUNTS, isDemoMode } from "@/lib/demo";
import { supabaseEnv } from "@/lib/supabase/env";

export const metadata = { title: "Masuk" };

export default async function LoginPage({ searchParams }: PageProps<"/login">) {
  const { error, ok } = await flash(searchParams);
  const demo = isDemoMode();

  return (
    <AuthShell title="Masuk" description="Pakai email dan kata sandi akunmu. Staf mendapat akun dari pemilik usaha.">
      <ForgetOfflinePage />
      {!supabaseEnv() && (
        <p className="mb-5 rounded-2xl bg-secondary-container px-4 py-3 text-sm text-on-secondary-container">
          Supabase belum dikonfigurasi. Salin <code>.env.example</code> ke <code>.env.local</code>, isi URL dan anon key, lalu
          jalankan ulang <code>npm run dev</code>.
        </p>
      )}
      <Notice error={error} ok={ok} />
      <form action={signIn} className="grid gap-4">
        <Field label="Email" name="email" type="email" autoComplete="email" required />
        <Field label="Kata sandi" name="password" type="password" autoComplete="current-password" minLength={8} required />
        <Submit className="mt-2 w-full">Masuk</Submit>
      </form>

      {demo && (
        <section aria-label="Masuk cepat demo" className="mt-6 border-t border-outline-variant/60 pt-5">
          <p className="text-sm font-extrabold">Masuk Cepat Demo (Warung Senja)</p>
          <p className="mt-0.5 text-xs text-on-surface-variant">
            Data fiktif 14 hari. PIN persetujuan void/refund: <strong className="num">123456</strong> (Pemilik) / <strong className="num">654321</strong> (Manajer).
          </p>
          <div className="mt-3 grid gap-2">
            {DEMO_ACCOUNTS.map((acc) => (
              <form key={acc.id} action={signInDemo}>
                <input type="hidden" name="role" value={acc.id} />
                <Submit look="tonal" className="min-h-11 w-full justify-between px-4 text-sm">
                  <span>{acc.roleLabel} · {acc.name}</span>
                  <span className="font-normal opacity-75">{acc.email}</span>
                </Submit>
              </form>
            ))}
          </div>
        </section>
      )}

      <p className="mt-6 text-sm text-on-surface-variant">
        Punya usaha dan belum terdaftar?{" "}
        <Link href="/signup" className="font-bold text-primary underline">Daftarkan usaha</Link>
      </p>
    </AuthShell>
  );
}
