// Bilinear tap-paired equivalent of the 13-tap Gaussian kernel (sigma ~ 2.0):
// pairs (+1,+2), (+3,+4), (+5,+6) and their negatives via hardware linear
// filtering, reducing 13 fetches per axis to 7 (26 -> 14 total) with identical
// weights.
static const float gaussCenterWeight = 0.199471;
static const float gaussPairWeights[3] =
{
   0.297018, // 0.176033 + 0.120985
   0.091754, // 0.064759 + 0.026995
   0.010980  // 0.008764 + 0.002216
};
static const float gaussPairOffsets[3] =
{
   1.407332, // (1 * 0.176033 + 2 * 0.120985) / 0.297018
   3.294211, // (3 * 0.064759 + 4 * 0.026995) / 0.091754
   5.201821  // (5 * 0.008764 + 6 * 0.002216) / 0.010980
};

float4 downsample(
		uniform Texture2D  rt : register(t0),
		uniform SamplerState s : register(s0),

		float2 uv: TEXCOORD0
	) : SV_TARGET
{
	float4 colOut = rt.Sample(s, uv);
	colOut.rgb *= colOut.rgb;
	return colOut;
}

float4 blurH(
		uniform Texture2D  rt : register(t0),
		uniform SamplerState s : register(s0),

		uniform float4 invMapSize,
		uniform float scaleGlowOffset,

		float2 uv: TEXCOORD0
	) : SV_TARGET
{
   float2 baseUv = uv + float2(-0.5, -0.5) * invMapSize.xy;
   float4 colOut = rt.Sample(s, baseUv) * gaussCenterWeight;
   [unroll] for (int i = 0; i < 3; i++)
   {
      float2 stepUv = float2(gaussPairOffsets[i] * scaleGlowOffset * invMapSize.x, 0.0);
      colOut += (rt.Sample(s, baseUv + stepUv) + rt.Sample(s, baseUv - stepUv)) * gaussPairWeights[i];
   }
   return colOut;
}

float4 blurV(
		uniform Texture2D  rt : register(t0),
		uniform SamplerState s : register(s0),

		uniform float4 invMapSize,
		uniform float scaleGlowOffset,

		float2 uv: TEXCOORD0
	) : SV_TARGET
{
   float2 baseUv = uv + float2(0.5, 0.5) * invMapSize.xy;
   float4 colOut = rt.Sample(s, baseUv) * gaussCenterWeight;
   [unroll] for (int i = 0; i < 3; i++)
   {
      float2 stepUv = float2(0.0, gaussPairOffsets[i] * scaleGlowOffset * invMapSize.y);
      colOut += (rt.Sample(s, baseUv + stepUv) + rt.Sample(s, baseUv - stepUv)) * gaussPairWeights[i];
   }
   return colOut;
}

float4 main_ps(
		uniform Texture2D sceneMap: register(t0),
		uniform SamplerState sceneSam: register(s0),

		uniform Texture2D blurMap: register(t1),
		uniform SamplerState blurSam: register(s1),

		uniform float glowPower,

		float2 uv: TEXCOORD0
	) : SV_TARGET
{
	return sceneMap.Sample(sceneSam, uv) + blurMap.Sample(blurSam, uv) * glowPower;
}
