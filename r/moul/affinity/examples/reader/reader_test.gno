package reader

func ExampleRender() {
	print(Render(""))
	// Output:
	// # People you may like
	// A stateless reader of the affinity graph. Append `:<address>` to this page to see who that address may like, from mutual ties two hops out.
}

func ExampleRender_upper() {
	print(Render("G1MANFRED47KZDUEC920Z88WFR64YLKSMDCEDLF5"))
	// Output:
	// # Not found
	// No such address: G1MANFRED47KZDUEC920Z88WFR64YLKSMDCEDLF5
}

func ExampleRender_empty() {
	print(Render("g1manfred47kzduec920z88wfr64ylksmdcedlf5"))
	// Output:
	// # People `g1manfre…dlf5` may like
	// *Nobody yet.*
	//
	// ## Their own declarations
	// *None.*
}
