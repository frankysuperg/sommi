import { NextResponse, type NextRequest } from 'next/server'

export function proxy(req: NextRequest) {
  const nonce = btoa(crypto.randomUUID())
  const desarrollo = process.env.NODE_ENV === 'development'
  const politica = [
    "default-src 'self'", `script-src 'self' 'nonce-${nonce}'${desarrollo ? " 'unsafe-eval'" : ''}`,
    "style-src 'self' 'unsafe-inline'", "object-src 'none'", "base-uri 'none'",
    "frame-ancestors 'none'", "form-action 'self'", "img-src 'self' data:",
    `connect-src 'self'${desarrollo ? ' ws://localhost:3000' : ''}`
  ].join('; ')
  const headers = new Headers(req.headers)
  headers.set('x-sitio',req.nextUrl.pathname.startsWith('/b/') || ['/cita','/pago'].includes(req.nextUrl.pathname) ? '1' : '0')
  headers.set('x-nonce',nonce)
  headers.set('Content-Security-Policy', politica)
  const res = NextResponse.next({ request: { headers } })
  res.headers.set('Content-Security-Policy', politica)
  res.headers.set('X-Content-Type-Options', 'nosniff')
  res.headers.set('Permissions-Policy', 'camera=(), microphone=(), geolocation=()')
  res.headers.set('Referrer-Policy', 'no-referrer')
  res.headers.set('Cross-Origin-Opener-Policy', 'same-origin')
  res.headers.set('Strict-Transport-Security', 'max-age=31536000; includeSubDomains')
  res.headers.set('Cache-Control', 'private, no-store')
  return res
}

export const config = { matcher: ['/((?!_next/|favicon.ico).*)'] }
