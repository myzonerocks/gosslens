/* The published contract's own headers, gathered for the translation step so
   the engine speaks the structures the project ships rather than a copy. */
/* One upstream header names bool without reaching for it, so it is reached
   for here rather than by changing somebody else's header. */
#include <stdbool.h>
#include "ofxImageEffect.h"
#include "ofxMemory.h"
#include "ofxMultiThread.h"
#include "ofxParametricParam.h"
#include "ofxProgress.h"
#include "ofxTimeLine.h"
#include "ofxMessage.h"
