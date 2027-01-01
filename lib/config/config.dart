// Application configuration
// Update check configuration
const String unyoReleasesEndpoint = 'https://api.github.com/repos/K3vinb5/Unyo/releases/latest';
const String unyoReleasesFallbackUrl = 'https://github.com/K3vinb5/Unyo/releases/latest';
// Canonical destinations shown in Settings -> About (WP #150). Kept here next
// to the release URLs so the dialog never hardcodes a link.
const String unyoSourceUrl = 'https://github.com/K3vinb5/Unyo';
const String unyoIssuesUrl = 'https://github.com/K3vinb5/Unyo/issues';
const String unyoReleasesUrl = 'https://github.com/K3vinb5/Unyo/releases';
/// Public documentation site (unyo-web Docusaurus site).
const String unyoDocumentationUrl = 'https://unyo.k3vinb5.dev/docs/intro';
// Identity shown by the in-app licence browser. The product name and the
// licence are proper nouns, so they are not translatable copy (i18n §3).
const String unyoAppName = 'Unyo';
/// The licence `LICENSE` grants at the repository root.
const String unyoLicenceName = 'BSD 3-Clause License';
// Locator configuration
const String applicationSupportDirectory = "applicationSupportDirectory";
const String loggedUserNotifier = 'loggedUserNotifier';
const String newUserNotifier = 'newUserNotifier';
// Anilist API configuration
const String anilistOAuthEndpoint = 'https://anilist.co/api/v2/oauth/token';
const String anilistAuthorizeEndpoint = 'https://anilist.co/api/v2/oauth/authorize';
/// Builds the authorization URL with a fresh per-attempt CSRF `state`.
Uri anilistAuthorizationUri(String state) =>
    Uri.parse(anilistAuthorizeEndpoint).replace(queryParameters: <String, String>{
      'client_id': anilistClientId,
      'redirect_uri': anilistRedirectUri,
      'response_type': 'code',
      'state': state,
    });
const String anilistRedirectUri = 'http://localhost:9999/auth';
const String anilistClientId = '17550';
const String anilistClientSecret = 'xI8KTZlKm2F3kHXLko1ArQ21bKap4MojgDTk6Ukx';
const String anilistGraphQlService = 'anilistGraphQlService';
const String anilistGraphQLEndpoint = 'https://graphql.anilist.co';
// Shikimori API configuration
const String shikimoriAuthorizeEndpoint = 'https://shikimori.io/oauth/authorize';
/// Builds the authorization URL with a fresh per-attempt CSRF `state`.
Uri shikimoriAuthorizationUri(String state) =>
    Uri.parse(shikimoriAuthorizeEndpoint).replace(queryParameters: <String, String>{
      'client_id': shikimoriClientId,
      'redirect_uri': shikimoriRedirectUri,
      'response_type': 'code',
      'scope': 'user_rates',
      'state': state,
    });
const String shikimoriRedirectUri = 'http://localhost:9999/auth';
const String shikimoriClientId = 'sIjHVKp4D3gusN53hob4tDnmvFYgySDiLpWJNTsfVcA';
const String shikimoriClientSecret = '6y39AFgZ8Ww6cESH_BzyZqYjZRSCrTy9meoY1nm2Cj0';
const String shikimoriGraphQlService = 'shikimoriGraphQlService';
const String shikimoriGraphQLEndpoint = 'https://shikimori.io/api/graphql';
/// OAuth2 token endpoint (multipart form, `grant_type=authorization_code` or
/// `refresh_token`). A refresh returns a **new access AND a new refresh token**,
/// and the access token lives 1 day (`raws/api/rest-oauth-guide-extracted.txt`).
const String shikimoriTokenEndpoint = 'https://shikimori.io/oauth/token';
/// Access-token lifetime, stated by the OAuth guide ("expired in 1 day").
/// A one-minute safety margin keeps a token from expiring mid-request.
const Duration shikimoriAccessTokenTtl = Duration(days: 1);
const Duration shikimoriAccessTokenExpiryMargin = Duration(minutes: 1);
// REST surface. The calendar exists **only** over REST (`/api/calendar`); the
// `/api/v1/calendar` path is a 404 page (WP #64 evidence
// `raws/api/rest-v1-calendar-404.html`). GraphQL has no calendar root field.
const String shikimoriRestEndpoint = 'https://shikimori.io/api';
const String shikimoriCalendarEndpoint = '$shikimoriRestEndpoint/calendar';
/// REST v2 list entries. GraphQL's `Mutation` root is a stub (`testField`), so
/// every write goes through this one (create/update/increment/destroy).
const String shikimoriUserRatesEndpoint = '$shikimoriRestEndpoint/v2/user_rates';
/// Relative poster paths (`/system/animes/original/1.jpg?…`) are served from
/// the site root, not from `/api`.
const String shikimoriSiteEndpoint = 'https://shikimori.io';
// Shikimori bans IPs that call its API without a meaningful User-Agent
// (shikimori.io/api/doc, "Restrictions"/"Requirements"), so every request —
// GraphQL today, REST once the calendar/user_rates work lands — carries this
// one header map instead of one literal per call site.
const Map<String, String> shikimoriRequestHeaders = <String, String>{
  'User-Agent': 'unyo (https://gitea.k3vinb5.dev/Unyo/unyo-app)',
};
// MyAnimeList API configuration
const String malClientId = 'fef5b177b2b139f10da16fdd8455f0a3';
/// OAuth2 authorization endpoint. Auth-code + **PKCE `plain` only** (S256 is
/// rejected); the query is built by `MalAuthService` because `code_challenge`
/// and `state` are per-login values (WP #156).
const String malAuthorizeEndpoint = 'https://myanimelist.net/v1/oauth2/authorize';
/// OAuth2 token endpoint (form-urlencoded — JSON answers
/// `unsupported_grant_type`). Public client (App Type "Other"): **no
/// client_secret** is ever sent.
const String malTokenEndpoint = 'https://myanimelist.net/v1/oauth2/token';
/// REST API base (v2). User calls use `Authorization: Bearer`; public reads
/// use `X-MAL-CLIENT-ID`.
const String malApiBase = 'https://api.myanimelist.net/v2';
const String malRedirectUri = 'http://localhost:9998/mal-auth';
/// `write:users` covers read + write of list data (the only scope needed).
const String malOAuthScope = 'write:users';
/// Access-token lifetime fallback (docs say 1 h; historically drifted, so the
/// returned `expires_in` is trusted when present).
const Duration malAccessTokenTtl = Duration(hours: 1);
const Duration malAccessTokenExpiryMargin = Duration(minutes: 1);
// Jikan v4 catalog configuration (WP #166)
/// Base of the **Jikan v4** API that serves MyAnimeList's catalog feeds, its
/// advanced search and the weekly schedule.
///
/// This is an unofficial Jikan v4 mirror (Tenrai, `https://api.tenrai.org/v1`),
/// not MyAnimeList itself: same paths, query parameters and response schema as
/// Jikan, read-only and anonymous (no account data or token is ever sent here).
/// Jikan's public host was discontinued on 2026-10-01 (`jikan-me/jikan-rest#613`);
/// a self-hosted Jikan is a drop-in alternative, so only this constant moves.
/// MyAnimeList's own v2 search (`/anime?q=...`, `/manga?q=...`) and season
/// (`/anime/season/...`) endpoints are the fallback if the mirror is unavailable.
///
/// Budget: Tenrai allows ~120 requests/min/IP; `JikanRateLimiter` deliberately
/// stays at the older, gentler 60/min (429 -> back off once, then degrade).
const String jikanBaseEndpoint = 'https://api.tenrai.org/v1';
/// Hard ceiling for one MyAnimeList / Jikan v4 HTTP request (WP #166),
/// covering both sending the request and reading its body. Without it a dead
/// host hangs the call for the OS SYN-retry window (~110 s observed live,
/// `research/unyo-166-mal-metadata-proof/EVIDENCE.md` §1), and the browse
/// refresh is serial, so one unreachable provider froze the whole screen.
const Duration malRequestTimeout = Duration(seconds: 15);
// Anizip API configuration
const String anizipBaseEndpoint = 'https://api.ani.zip';
// Aniski API configuration
const String aniskiBaseEndpoint = 'https://api.aniskip.com';
// Torrent API configuration
const String torrentServiceEndpoint = 'http://127.0.0.1:8090';
// Cache configuration
const String localhost = '127.0.0.1';
const Set<String> cacheDisabledEndpoints = <String>{
  anilistOAuthEndpoint,
};
const Set<String> cacheDisabledHosts = <String>{
  localhost,
};
const Set<String> cacheIgnoredHeaders = <String>{
  'Authorization'
};
// Extensions configuration
const String aniyomiExtensionsDefaultRepositoryUrl = 'https://raw.githubusercontent.com/yuzono/anime-repo/repo/index.json';
const String tachiyomiExtensionsDefaultRepositoryUrl = 'https://raw.githubusercontent.com/keiyoushi/extensions/repo/index.json';
/// Removed Gitea mirrors kept only so stored settings and installed-extension
/// rows can be migrated away from them on read/startup.
const String aniyomiExtensionsLegacyRepositoryUrl = 'https://gitea.k3vinb5.dev/Backups/kohi-den-extensions/raw/branch/main/index.min.json';
const String tachiyomiExtensionsLegacyRepositoryUrl = 'https://gitea.k3vinb5.dev/Backups/keiyoushi-extensions/raw/branch/repo/index.min.json';
