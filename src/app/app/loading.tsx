export default function AppLoading() {
  return (
    <div aria-busy="true" aria-label="Memuat halaman" className="grid animate-pulse gap-5">
      <div className="grid gap-2">
        <div className="h-9 w-48 rounded-2xl bg-surface-container" />
        <div className="h-4 w-72 max-w-full rounded-xl bg-surface-container" />
      </div>
      <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
        <div className="h-28 rounded-(--radius-card) bg-surface-container" />
        <div className="h-28 rounded-(--radius-card) bg-surface-container" />
        <div className="h-28 rounded-(--radius-card) bg-surface-container" />
        <div className="h-28 rounded-(--radius-card) bg-surface-container" />
      </div>
      <div className="h-64 rounded-(--radius-card) bg-surface-container" />
    </div>
  );
}
