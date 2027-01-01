const DEFAULT_MODEL = "gpt-6-luna";
// OpenAI turns off the gpt-4o and gpt-4.1 models on January 14, 2027. The first gpt-5 models are already off.
const RETIRED = /^gpt-(4|5(-|$))/;

/**
 * The model part of an OpenAI Responses request. A server setting can still pick
 * another model, but a retired name is ignored so an old setting can't break a feature.
 *
 * gpt-6-luna reasons by default, and those hidden tokens count toward max_output_tokens,
 * so short answers would be cut off. The older models did not reason; "none" matches that.
 * Some other models reject "none", so it is only sent for gpt-6-luna.
 */
export function openAIModel(setting) {
  const chosen = setting?.trim();
  const model = !chosen || RETIRED.test(chosen) ? DEFAULT_MODEL : chosen;
  return model === DEFAULT_MODEL ? { model, reasoning: { effort: "none" } } : { model };
}
