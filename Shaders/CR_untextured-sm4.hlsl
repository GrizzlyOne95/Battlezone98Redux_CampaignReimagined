void untextured_vertex(
	uniform float4x4 wvpMat,
	uniform float4 diffuseColor,

	in float4 iPosition : POSITION,
	in float4 iColor : COLOR0,

	out float4 vColor : COLOR0,
	out float vDepth : TEXCOORD1,

	out float4 oPosition : SV_POSITION
	)
{
	oPosition = mul(wvpMat, iPosition);
	vColor = iColor.bgra * diffuseColor;
	vDepth = oPosition.z;
}

// -------------------------------------------

// OpenShim's DX11 HDR pipeline renders the world into a linear FP16 target and
// marks it by binding 8193.5 at t30 (8195.5 with volumetric fog); its tonemap encodes to sRGB once at the
// end. CR shaders compose in display-referred colour, so decode the output to
// linear there, or the final encode applies twice (pale, washed-out colour).
Texture2D<float> crHdrLinearFlag : register(t30);
float3 cr_hdr_out(float3 c)
{
	const float crHdrFlag = crHdrLinearFlag.Load(int3(0, 0, 0));
	if (abs(crHdrFlag - 8193.5) > 0.01 && abs(crHdrFlag - 8195.5) > 0.01)
		return c;
	c = max(c, 0.0);
	return lerp(c / 12.92, pow((c + 0.055) / 1.055, 2.4), step(0.04045, c));
}
#define CR_HDR_OUT(c) (c).rgb = cr_hdr_out((c).rgb)

void untextured_fragment(
	uniform float3 fogColour,
	uniform float4 fogParams,

	in float4 vColor : COLOR0,
	in float vDepth : TEXCOORD1,

	out float4 oColor : SV_TARGET
#ifdef LOGDEPTH_ENABLE	
	, out float oDepth : SV_DEPTH
#endif
	)
{
	oColor = vColor;

	float fogValue = saturate((vDepth - fogParams.y) * fogParams.w);
	oColor.xyz = lerp(oColor.xyz, fogColour, fogValue);

#ifdef LOGDEPTH_ENABLE	
	const float C = 0.1;
	const float far = 1e+09;
	const float offset = 1.0;
	oDepth = log(C * vDepth + offset) / log(C * far + offset);
#endif
	CR_HDR_OUT(oColor);
}
