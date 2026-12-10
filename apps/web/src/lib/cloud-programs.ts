import type { Check } from "./programs";

export const workspaceKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;

export function saveProgramHref(key: string) {
  return `/workspace/#save=${encodeURIComponent(key)}`;
}

export function programDetailHref(id: string) {
  return `/programs/detail/?id=${encodeURIComponent(id)}`;
}

export interface LiveProgram {
  id: string;
  slug?: string | null;
  title: string;
  region: string;
  category: string;
  authority: string;
  description: string;
  source: string;
  published_at: string;
  live_version?: number;
  questions_spec?: Record<string, { label: string; hint?: string; min?: number; max?: number }>;
  rulepack_spec?: Record<string, unknown>;
}
export interface ProgramSearchCursor {
  published_at: string;
  id: string;
}

export interface ProgramSearchParams {
  query?: string;
  region?: string;
  category?: string;
  hasCheck?: boolean;
  limit?: number;
  cursor?: ProgramSearchCursor | null;
}

export interface ProgramSearchFacets {
  regions: string[];
  categories: string[];
}

export interface ProgramSearchResult {
  programs: LiveProgram[];
  total_count: number;
  catalog_count: number;
  facets: ProgramSearchFacets;
  has_more: boolean;
  next_cursor: ProgramSearchCursor | null;
}
export function buildProgramSearchParams(
  params: ProgramSearchParams = {},
) {
  return {
    query_input: params.query?.trim() ?? "",
    region_input: params.region ?? "",
    category_input: params.category ?? "",
    has_check: params.hasCheck ?? false,
    page_limit: Math.max(
      1,
      Math.min(100, Math.trunc(params.limit ?? 9)),
    ),
    cursor_published_at: params.cursor?.published_at ?? null,
    cursor_id: params.cursor?.id ?? null,
  };
}
export function toCheckFromLive(program: LiveProgram): Check | undefined {
  const rp = program.rulepack_spec as { id?: string; criteria?: unknown } | undefined;
  const qs = program.questions_spec;
  if (!rp || typeof rp.id !== "string" || !rp.id || !qs || typeof qs !== "object" || Array.isArray(qs) || Object.keys(qs).length === 0) {
    return undefined;
  }
  const criteria: Record<string, string | undefined> = {};
  if (Array.isArray(rp.criteria)) {
    for (const c of rp.criteria) {
      if (c && typeof c === "object" && typeof (c as { id?: unknown }).id === "string" && typeof (c as { description?: unknown }).description === "string") {
        criteria[(c as { id: string }).id] = (c as { description: string }).description;
      }
    }
  }
  return {
    id: rp.id,
    scope: `Evaluated locally using ${rp.id}.`,
    next: `Follow official guidance from ${program.authority}.`,
    questions: qs,
    criteria,
  };
}
export async function searchLivePrograms(
  params: ProgramSearchParams = {},
  signal?: AbortSignal,
): Promise<ProgramSearchResult> {
  if (!workspaceKey) {
    return {
      programs: [],
      total_count: 0,
      catalog_count: 0,
      facets: {
        regions: [],
        categories: [],
      },
      has_more: false,
      next_cursor: null,
    };
  }

  const response = await fetch(
    "/workspace-api/rest/v1/rpc/search_live_programs",
    {
      method: "POST",
      headers: {
        apikey: workspaceKey,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(
        buildProgramSearchParams(params),
      ),
      cache: "no-store",
      signal,
    },
  );

  if (!response.ok) {
    throw new Error(
      "Published listings are temporarily unavailable.",
    );
  }

  const result = await response.json();

  if (
    !result ||
    !Array.isArray(result.programs) ||
    !Number.isSafeInteger(result.total_count) ||
    result.total_count < 0 ||
    !Number.isSafeInteger(result.catalog_count) ||
    result.catalog_count < 0 ||
    !Array.isArray(result.facets?.regions) ||
    !Array.isArray(result.facets?.categories) ||
    !result.facets.regions.every(
      (value: unknown) => typeof value === "string",
    ) ||
    !result.facets.categories.every(
      (value: unknown) => typeof value === "string",
    ) ||
    typeof result.has_more !== "boolean" ||
    (
      result.next_cursor !== null &&
      (
        typeof result.next_cursor?.id !== "string" ||
        typeof result.next_cursor?.published_at !== "string"
      )
    ) ||
    result.has_more !== (result.next_cursor !== null)
  ) {
    throw new Error("Unexpected catalog response.");
  }

  return result as ProgramSearchResult;
}
export async function fetchLivePrograms(signal?: AbortSignal): Promise<LiveProgram[]> {
  if (!workspaceKey) return [];
  const entries: LiveProgram[] = [];
  const pageSize = 100;
  let cursor: LiveProgram | undefined;
  for (;;) {
    const query = new URLSearchParams({
      select: "id,slug,title,region,category,authority,description,source,published_at,questions_spec,rulepack_spec",
      order: "published_at.desc,id.asc",
      limit: String(pageSize),
    });
    if (cursor) {
      query.set("or", `(published_at.lt.${cursor.published_at},and(published_at.eq.${cursor.published_at},id.gt.${cursor.id}))`);
    }
    const response = await fetch(`/workspace-api/rest/v1/workspace_live_programs?${query}`, {
      headers: { apikey: workspaceKey },
      cache: "no-store",
      signal,
    });
    if (!response.ok) throw new Error("Published listings are temporarily unavailable.");
    const page: LiveProgram[] = await response.json();
    if (!Array.isArray(page)) throw new Error("Unexpected catalog response.");
    entries.push(...page.filter((item) => /^https:\/\//.test(item.source)));
    if (page.length < pageSize) return entries;
    cursor = page.at(-1);
  }
}

export async function fetchLiveProgramById(idOrSlug: string, signal?: AbortSignal): Promise<LiveProgram | null> {
  if (!workspaceKey || !idOrSlug) return null;
  const isUuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(idOrSlug);
  const query = new URLSearchParams({
    select: "id,slug,title,region,category,authority,description,source,published_at,questions_spec,rulepack_spec",
    limit: "1",
  });
  query.set(isUuid ? "id" : "slug", `eq.${idOrSlug}`);
  const response = await fetch(`/workspace-api/rest/v1/workspace_live_programs?${query}`, {
    headers: { apikey: workspaceKey },
    cache: "no-store",
    signal,
  });
  if (!response.ok) throw new Error("Could not load program details.");
  const rows: LiveProgram[] = await response.json();
  return rows[0] ?? null;
}
