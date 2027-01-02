// What the About section links to. Grooly itself never contacts GitHub.
export const repo = 'https://github.com/pratbhoir/grooly'

/** The browser and system in two words, for a problem report. Less than any site learns from the browser anyway. */
export function browserOf(ua: string) {
  const name = /Edg/.test(ua) ? 'Edge' : /OPR\//.test(ua) ? 'Opera' : /SamsungBrowser/.test(ua) ? 'Samsung Internet' : /Firefox|FxiOS/.test(ua) ? 'Firefox' : /Chrome|CriOS/.test(ua) ? 'Chrome' : /Safari/.test(ua) ? 'Safari' : 'Another browser'
  const on = /Android/.test(ua) ? 'Android' : /iPhone|iPad/.test(ua) ? 'iOS' : /Windows/.test(ua) ? 'Windows' : /CrOS/.test(ua) ? 'ChromeOS' : /Mac OS/.test(ua) ? 'macOS' : /Linux/.test(ua) ? 'Linux' : ''
  return on ? `${name} on ${on}` : name
}

/** GitHub's form for a new problem, with the versions written in it. The phone app writes the same one. */
export const reportAt = (versions: string) => `${repo}/issues/new?body=${encodeURIComponent(`**What happened?**\n\n\n**What did you expect?**\n\n\n**Versions**\n${versions}\n`)}`
