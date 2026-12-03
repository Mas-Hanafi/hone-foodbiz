import { signInDemo } from "@/app/auth/actions";
import { BrandLockup } from "@/components/brand";
import { Submit } from "@/components/submit-button";
import { ButtonLink } from "@/components/ui";
import { DEMO_ACCOUNTS, isDemoMode } from "@/lib/demo";

export default function Home() {
  const demo = isDemoMode();
  return (
    <main className="grid flex-1 place-items-center bg-primary-container px-4 py-14 text-on-primary-container">
      <div className="w-full max-w-3xl">
        <p><BrandLockup /></p>
        <h1 className="mt-6 text-5xl leading-[1.05] font-extrabold tracking-tight sm:text-6xl">
          Kasir dan catatan untuk warung sampai restoran.
        </h1>
        <p className="mt-5 max-w-lg text-lg opacity-90">
          Open source, gratis dipakai sendiri, siap offline, dan data tetap milik usahamu.
        </p>
        <div className="mt-8 flex flex-wrap gap-3">
          <ButtonLink href="/signup">Daftarkan usaha</ButtonLink>
          <ButtonLink href="/login" look="outlined">Masuk</ButtonLink>
        </div>

        {demo && (
          <section aria-labelledby="demo-heading" className="mt-10 rounded-(--radius-card) bg-surface-lowest p-5 text-on-surface shadow-card sm:p-6">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h2 id="demo-heading" className="text-xl font-extrabold">Coba Demo Langsung · Warung Senja</h2>
              <span className="rounded-full bg-secondary-container px-3 py-1 text-xs font-extrabold text-on-secondary-container">
                Data sintetis · PIN Void/Refund: 123456
              </span>
            </div>
            <p className="mt-1 text-sm text-on-surface-variant">
              Pilih peran untuk menguji alur kasir, pembatasan hak akses (RLS), stok, laporan, dan void/refund tanpa perlu daftar.
            </p>
            <div className="mt-4 grid gap-3 sm:grid-cols-3">
              {DEMO_ACCOUNTS.map((acc) => (
                <form key={acc.id} action={signInDemo} className="grid content-between gap-3 rounded-2xl bg-surface-low p-4">
                  <input type="hidden" name="role" value={acc.id} />
                  <div>
                    <p className="text-xs font-extrabold tracking-wide text-primary uppercase">{acc.roleLabel}</p>
                    <p className="mt-0.5 font-display text-lg font-extrabold">{acc.name}</p>
                    <p className="mt-1 text-xs text-on-surface-variant">{acc.summary}</p>
                    {acc.pin && <p className="num mt-1 text-xs font-bold text-tertiary">PIN persetujuan: {acc.pin}</p>}
                  </div>
                  <Submit look={acc.id === "owner" ? "filled" : "tonal"} className="min-h-10 w-full text-sm">
                    Masuk sebagai {acc.roleLabel}
                  </Submit>
                </form>
              ))}
            </div>
          </section>
        )}
      </div>
    </main>
  );
}
