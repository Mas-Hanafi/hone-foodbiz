export default function KasirLoading() {
  return (
    <div aria-busy="true" aria-label="Memuat layar kasir" className="grid h-dvh animate-pulse grid-rows-[3.75rem_1fr]">
      <div className="border-b border-outline-variant/60 bg-surface-low" />
      <div className="grid gap-4 p-4 lg:grid-cols-[1fr_24rem]">
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 xl:grid-cols-4">
          {Array.from({ length: 8 }, (_, i) => (
            <div key={i} className="h-44 rounded-(--radius-card) bg-surface-container" />
          ))}
        </div>
        <div className="hidden rounded-(--radius-card) bg-surface-low lg:block" />
      </div>
    </div>
  );
}
