import type { Metadata, Viewport } from "next";
import { Nunito, Nunito_Sans } from "next/font/google";
import "./globals.css";

const heading = Nunito({ subsets: ["latin"], weight: ["700", "800"], variable: "--font-heading" });
const body = Nunito_Sans({ subsets: ["latin"], weight: ["400", "600", "700"], variable: "--font-body" });

export const metadata: Metadata = {
  title: { default: "H One FoodBiz", template: "%s · H One FoodBiz" },
  description: "Kasir dan pencatatan untuk warung sampai restoran",
};

export const viewport: Viewport = {
  themeColor: "#fff8f4",
  colorScheme: "light",
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="id" className={`${heading.variable} ${body.variable} h-full antialiased`}>
      <body className="flex min-h-dvh flex-col">{children}</body>
    </html>
  );
}
