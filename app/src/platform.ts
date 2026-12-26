// 執行平台。後端的 app_info 是準據；取得之前（或失敗時）用 WebView 的 user agent 判斷。
export type Platform = "windows" | "linux" | "macos";

export function platformFromUserAgent(ua: string): Platform {
  if (ua.includes("Windows")) return "windows";
  if (ua.includes("Macintosh")) return "macos";
  return /Linux|X11/.test(ua) ? "linux" : "windows";
}
