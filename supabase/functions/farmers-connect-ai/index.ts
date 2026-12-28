import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const allowedOrigins = new Set([
  "https://farmers-connects-4kavejxzs-hm-os.vercel.app",
  "https://ecofarms-limited.vercel.app",
  "https://heezmos.github.io",
  "http://localhost:5173",
]);

function corsHeaders(origin: string | null) {
  const headers = new Headers({
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Max-Age": "600",
    Vary: "Origin",
  });

  if (origin && allowedOrigins.has(origin)) {
    headers.set("Access-Control-Allow-Origin", origin);
  }

  return headers;
}

function json(body: unknown, status = 200, origin: string | null = null) {
  const headers = corsHeaders(origin);
  headers.set("Content-Type", "application/json; charset=utf-8");
  return new Response(JSON.stringify(body), { status, headers });
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin");

  if (origin && !allowedOrigins.has(origin)) {
    return json({ error: "This application origin is not allowed." }, 403);
  }

  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders(origin) });
  }

  if (req.method !== "POST") {
    return json({ error: "Method not allowed." }, 405, origin);
  }

  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) {
    return json({ error: "Please sign in to use Farmers Connect AI." }, 401, origin);
  }

  const geminiKey = Deno.env.get("GEMINI_API_KEY");
  if (!geminiKey) {
    return json(
      { error: "Farmers Connect AI is not fully configured. The Gemini server connection is missing." },
      503,
      origin,
    );
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const supabaseAnonKey =
    Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");

  if (!supabaseUrl || !supabaseAnonKey) {
    return json({ error: "The workspace connection is not configured." }, 503, origin);
  }

  try {
    const body = await req.json().catch(() => null);
    const question = body?.question;
    const organizationId = body?.organization_id;

    if (typeof question !== "string" || !question.trim()) {
      return json({ error: "Enter a question first." }, 400, origin);
    }
    if (question.trim().length > 4000) {
      return json({ error: "Please keep questions under 4,000 characters." }, 400, origin);
    }
    if (
      typeof organizationId !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(
        organizationId,
      )
    ) {
      return json({ error: "The active organization could not be identified." }, 400, origin);
    }

    const userClient = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: userData, error: userError } = await userClient.auth.getUser();
    if (userError || !userData.user) {
      return json({ error: "Your session could not be verified. Please sign in again." }, 401, origin);
    }

    // Match the Hub's existing AI allowance: 20 successful questions per user per hour.
    const rateLimitSince = new Date(Date.now() - 60 * 60 * 1000).toISOString();
    const { count: recentRequests, error: rateLimitError } = await userClient
      .from("fc_ai_interactions")
      .select("id", { count: "exact", head: true })
      .eq("organization_id", organizationId)
      .eq("user_id", userData.user.id)
      .gte("created_at", rateLimitSince);

    if (rateLimitError) {
      return json({ error: "The AI request limit could not be checked. Please try again." }, 503, origin);
    }
    if ((recentRequests ?? 0) >= 20) {
      return json(
        { error: "You have reached the limit of 20 AI questions per hour. Please try again later." },
        429,
        origin,
      );
    }

    // fc_ai_context independently verifies active organization membership using auth.uid().
    const { data: workspace, error: contextError } = await userClient.rpc("fc_ai_context", {
      p_org_id: organizationId,
    });
    if (contextError || !workspace) {
      return json({ error: "Could not securely read your workspace records." }, 403, origin);
    }

    const prompt = `You are Farmers Connect AI, a practical agricultural and agribusiness assistant for farmers and agricultural operators in Sierra Leone and West Africa.

Answer accurately and clearly. Use supplied Farmers Connect workspace data as the authoritative source for organization-specific facts. Never invent farm records, harvest figures, buyer demand, prices, dates, yields, or local conditions.

For agricultural knowledge, use Google Search grounding to check current and credible sources where relevant. Prefer government agricultural agencies, universities, FAO, CGIAR, IITA, extension services, and established research organizations. Prioritize Sierra Leone and West Africa evidence. Distinguish general guidance from locally verified facts. If sources disagree or local information is unavailable, say so. Never fabricate citations. For pesticide, veterinary, food safety, or other high-risk recommendations, avoid unsupported exact dosages and advise checking approved product labels or qualified local extension professionals.

For live weather, current market prices, or recent events, search for current information and state the location/date covered. If you cannot verify it, say so. If important context is missing (crop, district, soil, season, symptoms), ask a concise clarifying question rather than guessing.

Use straightforward language and short headings or numbered steps when helpful. Clearly distinguish workspace records from external research and practical recommendations.

FARMERS CONNECT WORKSPACE DATA (JSON):
${JSON.stringify(workspace ?? {})}

USER QUESTION:
${question.trim()}`;

    const response = await fetch("https://generativelanguage.googleapis.com/v1beta/interactions", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-goog-api-key": geminiKey,
      },
      body: JSON.stringify({
        model: "gemini-3.8-flash",
        input: prompt,
        tools: [{ type: "google_search" }],
        store: false,
      }),
      signal: AbortSignal.timeout(45_000),
    });

    const payload = await response.json().catch(() => null);

    if (!response.ok) {
      const providerMessage =
        payload?.error?.message || "Google Gemini could not complete the request.";
      const status =
        response.status === 429
          ? 429
          : response.status === 400
            ? 400
            : response.status >= 500
              ? 502
              : 503;

      // Preserve quota exhaustion as HTTP 429 instead of incorrectly reporting HTTP 400.
      return json(
        {
          error: providerMessage,
          code: payload?.error?.status ?? null,
          provider: "Google Gemini",
        },
        status,
        origin,
      );
    }

    const outputSteps = Array.isArray(payload?.steps)
      ? payload.steps.filter((step: any) => step.type === "model_output")
      : [];
    const textParts = outputSteps
      .flatMap((step: any) => step.content ?? [])
      .filter((part: any) => part.type === "text" && typeof part.text === "string");
    const answer = textParts.map((part: any) => part.text).join("\n\n").trim();

    const citations = textParts
      .flatMap((part: any) => part.annotations ?? [])
      .filter(
        (item: any) =>
          item.type === "url_citation" && /^https?:\/\//.test(item.url ?? ""),
      )
      .map((item: any) => ({ title: item.title || item.url, url: item.url }))
      .filter(
        (item: any, index: number, all: any[]) =>
          all.findIndex((candidate: any) => candidate.url === item.url) === index,
      )
      .slice(0, 8);

    if (!answer) {
      return json({ error: "Gemini returned an empty answer. Please try again." }, 502, origin);
    }

    return json(
      {
        answer,
        citations,
        provider: "Google Gemini",
        model: payload.model || "gemini-3.8-flash",
        workspaceGeneratedAt: workspace?.generated_at ?? null,
      },
      200,
      origin,
    );
  } catch (error) {
    console.error("farmers-connect-ai error", {
      name: error instanceof Error ? error.name : "UnknownError",
      message: error instanceof Error ? error.message : "Unknown failure",
    });

    if (error instanceof Error && error.name === "TimeoutError") {
      return json(
        { error: "Google Gemini took too long to respond. Please try again." },
        504,
        origin,
      );
    }

    return json({ error: "Farmers Connect AI is temporarily unavailable." }, 502, origin);
  }
});
