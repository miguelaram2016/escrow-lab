import type { ReactNode } from 'react';
import './style.css';
export const metadata = {title: 'Escrow Lab', description: 'Local smart contract learning environment'};
export default function Layout({children}: {children:ReactNode}) {return <html lang="en"><body>{children}</body></html>}
