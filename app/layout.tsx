import type { Metadata } from 'next';
import './globals.css';
export const metadata: Metadata = { title: 'Dragonwilds Exchange', description: 'Private player-to-player trading marketplace for your Dragonwilds community.' };
export default function RootLayout({children}:{children:React.ReactNode}) { return <html lang="en"><body>{children}</body></html>; }
