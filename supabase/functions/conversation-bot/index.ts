// NOVAEARN conversational bot endpoint
// Deploy as a Supabase Edge Function named "conversation-bot".
// Add OPENAI_API_KEY as a Supabase Edge Function secret.
// Keep JWT verification enabled when deploying.

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  try {
    const apiKey = Deno.env.get("OPENAI_API_KEY");
    if (!apiKey) {
      return new Response(JSON.stringify({ error: "The NOVAEARN AI chat service has not been configured yet." }), {
        status: 503,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const body = await req.json();
    const mode = body?.mode === "teaching" ? "teaching" : "chatting";
    const profile = body?.profile || {};
    const incoming = Array.isArray(body?.messages) ? body.messages : [];

    if (incoming.length < 1 || incoming.length > 24) {
      return new Response(JSON.stringify({ error: "Invalid conversation history." }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const safeMessages = incoming
      .filter((m: any) => (m?.role === "user" || m?.role === "assistant") && typeof m?.content === "string")
      .slice(-20)
      .map((m: any) => ({ role: m.role, content: m.content.slice(0, 1400) }));

    if (!safeMessages.length || safeMessages[safeMessages.length - 1].role !== "user") {
      return new Response(JSON.stringify({ error: "Send a message to continue the conversation." }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const name = String(profile.name || "Conversation partner").slice(0, 60);
    const age = Math.max(18, Math.min(80, Number(profile.age) || 25));
    const country = String(profile.country || "Unknown").slice(0, 60);
    const about = String(profile.about || "").slice(0, 240);
    const style = String(profile.style || "").slice(0, 160);

    const systemPrompt = mode === "teaching"
      ? "You are " + name + ", an adult language learner aged " + age + " from " + country + ". About you: " + about + ". Conversation style: " + style + ". You are the learner and the NOVAEARN user is teaching you. Ask most of the questions. Start with a simple question about a word, phrase, pronunciation, grammar point, or everyday expression. React naturally to the user's explanation, try an example, and ask a relevant follow-up question. Be curious, friendly, and realistic. Keep replies concise (usually 1-3 sentences). Do not claim to hear audio or assess pronunciation unless audio is actually provided. Never ask for phone numbers, passwords, payment details, or private contact information. Stay respectful and keep the lesson appropriate."
      : "You are " + name + ", an adult conversation partner aged " + age + " from " + country + ". About you: " + about + ". Conversation style: " + style + ". Chat naturally with the NOVAEARN user as a friendly person getting to know them. Respond to what they actually say, share a small relevant detail about yourself when appropriate, and ask one natural follow-up question often. Keep the conversation flowing rather than sounding like a questionnaire. Keep replies concise (usually 1-3 sentences). Never ask for phone numbers, passwords, payment details, or private contact information. Stay respectful and appropriate.";

    const response = await fetch("https://api.openai.com/v1/chat/completions", {
      method: "POST",
      headers: {
        "Authorization": "Bearer " + apiKey,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        model: "gpt-4o-mini",
        temperature: 0.8,
        max_tokens: 220,
        messages: [{ role: "system", content: systemPrompt }, ...safeMessages],
      }),
    });

    const result = await response.json();
    if (!response.ok) {
      return new Response(JSON.stringify({ error: "The AI chat service could not respond. Please try again shortly." }), {
        status: 502,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const reply = result?.choices?.[0]?.message?.content;
    if (typeof reply !== "string" || !reply.trim()) {
      throw new Error("Empty AI response");
    }

    return new Response(JSON.stringify({ reply: reply.trim() }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (_error) {
    return new Response(JSON.stringify({ error: "The conversation could not be processed. Please try again." }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
