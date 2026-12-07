--!strict
tern.route.link(function(link: LinkRequest): RouteDecision?
	if link.url == "tern-spheres://host-page" then
		return { block = "spheres.page", how = "over" }
	end
	return nil
end)
