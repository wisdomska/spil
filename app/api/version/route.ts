/**
 * GET /api/version: the deployed commit, so CI can wait for its own deployment. Fixed at build
 * time, so it is served as a static file and never starts a server function.
 */
export function GET() {
  return Response.json({
    sha: process.env.VERCEL_GIT_COMMIT_SHA ?? "local",
    env: process.env.APP_ENV ?? "local",
  });
}
