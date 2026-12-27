/* Two source clips, an animated parameter, a region of definition and an
  identity answer. Written against the project's published headers, so the
  structures and names here are the contract's own and a host that mistakes
  either is found out. */

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "ofxImageEffect.h"

static OfxHost *the_host = NULL;
static const OfxPropertySuiteV1 *props = NULL;
static const OfxImageEffectSuiteV1 *effects = NULL;
static const OfxParameterSuiteV1 *params = NULL;

static void set_host(OfxHost *host) { the_host = host; }

static OfxStatus describe(OfxImageEffectHandle effect) {
  OfxPropertySetHandle out = NULL;
  if (effects->getPropertySet(effect, &out) != kOfxStatOK) return kOfxStatFailed;
  props->propSetString(out, kOfxPropLabel, 0, "Reference Dissolve");
  props->propSetString(out, kOfxImageEffectPropSupportedContexts, 0, kOfxImageEffectContextTransition);
  props->propSetString(out, kOfxImageEffectPropSupportedPixelDepths, 0, kOfxBitDepthByte);
  props->propSetString(out, kOfxImageEffectPropSupportedPixelDepths, 1, kOfxBitDepthFloat);
  return kOfxStatOK;
}

/* Asked how it wants its clips, the dissolve asks for reals on every one:
   a blend between two pictures is exact there and rounded at a byte. */
static OfxStatus clip_preferences(OfxPropertySetHandle out_args) {
  props->propSetString(out_args, "OfxImageClipPropDepth_" kOfxImageEffectTransitionSourceFromClipName, 0, kOfxBitDepthFloat);
  props->propSetString(out_args, "OfxImageClipPropDepth_" kOfxImageEffectTransitionSourceToClipName, 0, kOfxBitDepthFloat);
  props->propSetString(out_args, "OfxImageClipPropDepth_" kOfxImageEffectOutputClipName, 0, kOfxBitDepthFloat);
  return kOfxStatOK;
}

static OfxStatus describe_in_context(OfxImageEffectHandle effect) {
  OfxPropertySetHandle from = NULL, to = NULL, output = NULL, mix = NULL;
  if (effects->clipDefine(effect, kOfxImageEffectTransitionSourceFromClipName, &from) != kOfxStatOK) return kOfxStatFailed;
  if (effects->clipDefine(effect, kOfxImageEffectTransitionSourceToClipName, &to) != kOfxStatOK) return kOfxStatFailed;
  if (effects->clipDefine(effect, kOfxImageEffectOutputClipName, &output) != kOfxStatOK) return kOfxStatFailed;
  if (params->paramDefine((OfxParamSetHandle)effect, kOfxParamTypeDouble, kOfxImageEffectTransitionParamName, &mix) != kOfxStatOK) return kOfxStatFailed;
  props->propSetDouble(mix, kOfxParamPropDefault, 0, 0.0);
  props->propSetDouble(mix, kOfxParamPropMin, 0, 0.0);
  props->propSetDouble(mix, kOfxParamPropMax, 0, 1.0);
  props->propSetInt(mix, kOfxParamPropAnimates, 0, 1);
  return kOfxStatOK;
}

/* What this effect covers: everything its first source does. */
static OfxStatus region_of_definition(OfxImageEffectHandle effect, OfxPropertySetHandle in_args, OfxPropertySetHandle out_args) {
  OfxImageClipHandle from = NULL;
  OfxPropertySetHandle unused = NULL, image = NULL;
  double when = 0;
  props->propGetDouble(in_args, kOfxPropTime, 0, &when);
  if (effects->clipGetHandle(effect, kOfxImageEffectTransitionSourceFromClipName, &from, &unused) != kOfxStatOK) return kOfxStatFailed;
  if (effects->clipGetImage(from, when, NULL, &image) != kOfxStatOK) return kOfxStatFailed;
  int bounds[4] = {0, 0, 0, 0};
  for (int at = 0; at < 4; at++) props->propGetInt(image, kOfxImagePropBounds, at, &bounds[at]);
  for (int at = 0; at < 4; at++) props->propSetDouble(out_args, kOfxImageEffectPropRegionOfDefinition, at, (double)bounds[at]);
  effects->clipReleaseImage(image);
  return kOfxStatOK;
}

/* Nothing is drawn where the transition has not started: the host can take
   the first source untouched and skip the render. */
static OfxStatus is_identity(OfxImageEffectHandle effect, OfxPropertySetHandle in_args, OfxPropertySetHandle out_args) {
  OfxParamHandle mix = NULL;
  OfxPropertySetHandle unused = NULL;
  double when = 0, amount = 0;
  props->propGetDouble(in_args, kOfxPropTime, 0, &when);
  if (params->paramGetHandle((OfxParamSetHandle)effect, kOfxImageEffectTransitionParamName, &mix, &unused) != kOfxStatOK) return kOfxStatFailed;
  if (params->paramGetValueAtTime(mix, when, &amount) != kOfxStatOK) return kOfxStatFailed;
  if (amount > 0.0) return kOfxStatReplyDefault;
  props->propSetString(out_args, kOfxPropName, 0, kOfxImageEffectTransitionSourceFromClipName);
  return kOfxStatOK;
}

static OfxStatus render(OfxImageEffectHandle effect, OfxPropertySetHandle in_args) {
  OfxImageClipHandle from_clip = NULL, to_clip = NULL, output_clip = NULL;
  OfxParamHandle mix = NULL;
  OfxPropertySetHandle unused = NULL;
  if (effects->clipGetHandle(effect, kOfxImageEffectTransitionSourceFromClipName, &from_clip, &unused) != kOfxStatOK) return kOfxStatFailed;
  if (effects->clipGetHandle(effect, kOfxImageEffectTransitionSourceToClipName, &to_clip, &unused) != kOfxStatOK) return kOfxStatFailed;
  if (effects->clipGetHandle(effect, kOfxImageEffectOutputClipName, &output_clip, &unused) != kOfxStatOK) return kOfxStatFailed;
  if (params->paramGetHandle((OfxParamSetHandle)effect, kOfxImageEffectTransitionParamName, &mix, &unused) != kOfxStatOK) return kOfxStatFailed;

  double when = 0, amount = 0;
  props->propGetDouble(in_args, kOfxPropTime, 0, &when);
  /* Read without a time: the host answers at the time being rendered. */
  if (params->paramGetValue(mix, &amount) != kOfxStatOK) return kOfxStatFailed;
  if (amount < 0) amount = 0;
  if (amount > 1) amount = 1;

  int window[4] = {0, 0, 0, 0};
  for (int at = 0; at < 4; at++) props->propGetInt(in_args, kOfxImageEffectPropRenderWindow, at, &window[at]);

  OfxPropertySetHandle from = NULL, to = NULL, output = NULL;
  if (effects->clipGetImage(from_clip, when, NULL, &from) != kOfxStatOK) return kOfxStatFailed;
  if (effects->clipGetImage(to_clip, when, NULL, &to) != kOfxStatOK) return kOfxStatFailed;
  if (effects->clipGetImage(output_clip, when, NULL, &output) != kOfxStatOK) return kOfxStatFailed;

  void *from_pixels = NULL, *to_pixels = NULL, *out_pixels = NULL;
  int from_row = 0, to_row = 0, out_row = 0;
  props->propGetPointer(from, kOfxImagePropData, 0, &from_pixels);
  props->propGetPointer(to, kOfxImagePropData, 0, &to_pixels);
  props->propGetPointer(output, kOfxImagePropData, 0, &out_pixels);
  props->propGetInt(from, kOfxImagePropRowBytes, 0, &from_row);
  props->propGetInt(to, kOfxImagePropRowBytes, 0, &to_row);
  props->propGetInt(output, kOfxImagePropRowBytes, 0, &out_row);
  if (!from_pixels || !to_pixels || !out_pixels) return kOfxStatFailed;

  /* The depth is the output image's own; the host hands every clip the same. */
  char *depth = NULL;
  props->propGetString(output, kOfxImageEffectPropPixelDepth, 0, &depth);
  int reals = depth && strcmp(depth, kOfxBitDepthFloat) == 0;

  for (int row = window[1]; row < window[3]; row++) {
    for (int column = window[0]; column < window[2]; column++) {
      size_t at = (size_t)column * 4;
      if (reals) {
        const float *a = (const float *)((const uint8_t *)from_pixels + (size_t)row * (size_t)from_row);
        const float *b = (const float *)((const uint8_t *)to_pixels + (size_t)row * (size_t)to_row);
        float *into = (float *)((uint8_t *)out_pixels + (size_t)row * (size_t)out_row);
        for (int channel = 0; channel < 4; channel++) into[at + channel] = (float)(a[at + channel] * (1.0 - amount) + b[at + channel] * amount);
      } else {
        const uint8_t *a = (const uint8_t *)from_pixels + (size_t)row * (size_t)from_row;
        const uint8_t *b = (const uint8_t *)to_pixels + (size_t)row * (size_t)to_row;
        uint8_t *into = (uint8_t *)out_pixels + (size_t)row * (size_t)out_row;
        for (int channel = 0; channel < 4; channel++) {
          double held = (double)a[at + channel] * (1.0 - amount) + (double)b[at + channel] * amount;
          into[at + channel] = (uint8_t)(held + 0.5);
        }
      }
    }
  }
  effects->clipReleaseImage(from);
  effects->clipReleaseImage(to);
  effects->clipReleaseImage(output);
  return kOfxStatOK;
}

static OfxStatus main_entry(const char *action, const void *handle, OfxPropertySetHandle in_args, OfxPropertySetHandle out_args) {
  if (strcmp(action, kOfxActionLoad) == 0) {
    if (!the_host) return kOfxStatFailed;
    props = (const OfxPropertySuiteV1 *)the_host->fetchSuite(the_host->host, kOfxPropertySuite, 1);
    effects = (const OfxImageEffectSuiteV1 *)the_host->fetchSuite(the_host->host, kOfxImageEffectSuite, 1);
    params = (const OfxParameterSuiteV1 *)the_host->fetchSuite(the_host->host, kOfxParameterSuite, 1);
    return (props && effects && params) ? kOfxStatOK : kOfxStatErrMissingHostFeature;
  }
  if (strcmp(action, kOfxActionUnload) == 0) return kOfxStatOK;
  if (strcmp(action, kOfxActionDescribe) == 0) return describe((OfxImageEffectHandle)handle);
  if (strcmp(action, kOfxImageEffectActionDescribeInContext) == 0) return describe_in_context((OfxImageEffectHandle)handle);
  if (strcmp(action, kOfxActionCreateInstance) == 0) return kOfxStatOK;
  if (strcmp(action, kOfxActionDestroyInstance) == 0) return kOfxStatOK;
  if (strcmp(action, kOfxImageEffectActionGetRegionOfDefinition) == 0)
    return region_of_definition((OfxImageEffectHandle)handle, in_args, out_args);
  if (strcmp(action, kOfxImageEffectActionIsIdentity) == 0)
    return is_identity((OfxImageEffectHandle)handle, in_args, out_args);
  if (strcmp(action, kOfxImageEffectActionRender) == 0) return render((OfxImageEffectHandle)handle, in_args);
  if (strcmp(action, kOfxImageEffectActionGetClipPreferences) == 0) return clip_preferences(out_args);
  return kOfxStatReplyDefault;
}

static OfxPlugin the_plugin = {
    kOfxImageEffectPluginApi, 1, "goss.reference.dissolve", 1, 0, set_host, main_entry,
};

int OfxGetNumberOfPluginsDissolve(void) { return 1; }

OfxPlugin *OfxGetPluginDissolve(int index) { return index == 0 ? &the_plugin : NULL; }
