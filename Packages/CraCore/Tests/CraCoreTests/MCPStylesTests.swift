import CraCore
import Foundation
import Testing

struct MCPStylesTests {
    @Test func argumentValidationAndParsing() {
        #expect(MCPStyles.problem(arguments: ["ref": "e-1"]) == nil)
        #expect(MCPStyles.problem(arguments: ["selector": "#hero"]) == nil)
        #expect(MCPStyles.problem(arguments: [:]) == "page_styles needs a target: ref or selector.")
        #expect(MCPStyles.problem(arguments: ["ref": "e-1", "selector": "#hero"]) == "Give one target: ref or selector.")
        #expect(MCPStyles.problem(arguments: ["ref": ""]) == "ref is not one page_snapshot returned.")
        #expect(MCPStyles.problem(arguments: ["ref": String(repeating: "x", count: 101)]) == "ref is not one page_snapshot returned.")
        #expect(MCPStyles.problem(arguments: ["selector": ""]) == "selector must be 1–2048 bytes.")
        #expect(MCPStyles.problem(arguments: ["selector": String(repeating: "a", count: 2049)]) == "selector must be 1–2048 bytes.")
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "properties": []]) == MCPStyles.propertiesError)
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "properties": ["bad name"]]) == MCPStyles.propertiesError)
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "properties": Array(repeating: "color", count: 51)]) == MCPStyles.propertiesError)
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "includeInherited": 1]) == "includeInherited must be true or false.")
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "includeUserAgent": "yes"]) == "includeUserAgent must be true or false.")
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "offset": -1]) == "offset must be at least 0.")
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "offset": 1.5]) == "offset must be a whole number.")
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "limit": 0]) == "limit must be at least 1.")
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "limit": 101]) == "limit must be at most 100.")

        let parsed = MCPStyles.parse([
            "selector": "#cta",
            "properties": ["Color", "--BrandBg", "color", "-webkit-line-clamp"],
            "includeInherited": true,
            "includeUserAgent": true,
            "offset": 2,
            "limit": 10,
        ])
        #expect(parsed == MCPStyles.Options(
            target: .selector("#cta"),
            properties: ["color", "--BrandBg", "-webkit-line-clamp"],
            includeInherited: true,
            includeUserAgent: true,
            offset: 2,
            limit: 10
        ))
        #expect(MCPStyles.parse(["ref": "e-1", "selector": "#cta"]) == nil)
    }

    @Test func metadataAndElementSummaryParsing() {
        let meta = MCPStyles.StyleSheetMeta.parse(header: [
            "styleSheetId": "s-1",
            "sourceURL": "https://cdn.example.com/app.css?token=secret",
            "origin": "regular",
            "isInline": false,
            "startLine": 3,
        ])
        #expect(meta == MCPStyles.StyleSheetMeta(
            styleSheetId: "s-1",
            sourceURL: "https://cdn.example.com/app.css?token=secret",
            origin: "regular",
            isInline: false,
            startLine: 3
        ))
        #expect(MCPStyles.StyleSheetMeta.parse(header: ["styleSheetId": ""]) == nil)

        let el = MCPStyles.ElementSummary.parse(describeNode: [
            "node": ["nodeType": 1, "localName": "button", "attributes": ["id", "save", "class", "btn primary  active"]]
        ])
        #expect(el == MCPStyles.ElementSummary(tag: "button", id: "save", classes: ["btn", "primary", "active"]))
        #expect(MCPStyles.ElementSummary.parse(describeNode: ["node": ["nodeType": 3, "nodeName": "#text"]]) == nil)

        #expect(MCPStyles.isDetached(computed: [:]))
        #expect(MCPStyles.isDetached(computed: ["computedStyle": []]))
        #expect(MCPStyles.isDetached(computed: ["computedStyle": [["name": "display", "value": ""], ["name": "color", "value": ""]]]))
        #expect(!MCPStyles.isDetached(computed: ["computedStyle": [["name": "display", "value": "none"]]]))
    }

    @Test func cascadeOrderingOverridesAtRulesAndSourceRedaction() throws {
        let sheets: [String: MCPStyles.StyleSheetMeta] = [
            "sheet-ext": MCPStyles.StyleSheetMeta(
                styleSheetId: "sheet-ext",
                sourceURL: "https://cdn.example.com/theme.css?v=1&token=hunter2",
                origin: "regular",
                isInline: false,
                startLine: 0
            ),
            "sheet-inline": MCPStyles.StyleSheetMeta(
                styleSheetId: "sheet-inline",
                sourceURL: "",
                origin: "regular",
                isInline: true,
                startLine: 4
            ),
        ]
        let computed: [String: Any] = [
            "computedStyle": [
                ["name": "color", "value": "rgb(0, 128, 0)"],
                ["name": "background-color", "value": "rgb(37, 99, 235)"],
                ["name": "display", "value": "inline-flex"],
                ["name": "custom-unlisted", "value": "ignored-default"],
                ["name": "clip-path", "value": "inset(0px)"],
                ["name": "--brand-bg", "value": "#2563eb"],
                ["name": "--fallback-bg", "value": "#111827"],
            ]
        ]
        // CDP lists matchedCSSRules from lowest to highest priority.
        let matched: [String: Any] = [
            "inlineStyle": [
                "cssProperties": [
                    ["name": "color", "value": "purple", "range": ["startLine": 0]],
                ]
            ],
            "attributesStyle": [
                "cssProperties": [
                    ["name": "width", "value": "120px"],
                ]
            ],
            "matchedCSSRules": [
                // User-agent rule (lowest, hidden unless includeUserAgent=true)
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "user-agent",
                        "selectorList": ["text": "button", "selectors": [["text": "button"]]],
                        "style": ["cssProperties": [["name": "display", "value": "inline-block"]]],
                    ],
                ],
                // Low-priority author rule: color !important beats normal inline, background-color is overridden
                [
                    "matchingSelectors": [1],
                    "rule": [
                        "origin": "regular",
                        "styleSheetId": "sheet-ext",
                        "selectorList": [
                            "text": ".other, .btn",
                            "selectors": [["text": ".other"], ["text": ".btn"]],
                            "range": ["startLine": 9],
                        ],
                        "layers": [["text": "base"]],
                        "media": [["text": "(min-width: 600px)", "source": "mediaRule"]],
                        "style": [
                            "cssProperties": [
                                ["name": "background-color", "value": "#999", "range": ["startLine": 10]],
                                ["name": "color", "value": "green !important", "important": true, "range": ["startLine": 11]],
                                ["name": "display", "value": "none", "disabled": true, "range": ["startLine": 12]],
                                ["name": "bogus", "value": "???", "parsedOk": false, "range": ["startLine": 13]],
                            ]
                        ],
                    ],
                ],
                // High-priority author rule: duplicate property inside same rule + var() + custom clip-path
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "regular",
                        "styleSheetId": "sheet-inline",
                        "selectorList": [
                            "text": ".btn.primary",
                            "selectors": [["text": ".btn.primary"]],
                            "range": ["startLine": 20],
                        ],
                        "supports": [["text": "(display: flex)"]],
                        "containerQueries": [["text": "(min-width: 300px)"]],
                        "style": [
                            "cssProperties": [
                                ["name": "background-color", "value": "#ccc", "range": ["startLine": 21]],
                                ["name": "background-color", "value": "var(--brand-bg)", "range": ["startLine": 22]],
                                ["name": "clip-path", "value": "inset(0px)", "range": ["startLine": 23]],
                            ]
                        ],
                    ],
                ],
            ],
        ]

        let result = MCPStyles.format(
            computed: computed,
            matched: matched,
            styleSheets: sheets,
            options: MCPStyles.Options(target: .selector(".btn.primary")),
            element: MCPStyles.ElementSummary(tag: "button", id: "cta", classes: ["btn", "primary"]),
            redactURL: MCPRedaction.url
        )

        #expect(result["contentTrust"] as? String == "untrusted")
        #expect(result["ruleCount"] as? Int == 2)
        let computedOut = try #require(result["computed"] as? [String: String])
        #expect(computedOut["color"] == "rgb(0, 128, 0)")
        #expect(computedOut["clip-path"] == "inset(0px)")
        #expect(computedOut["--brand-bg"] == "#2563eb")
        #expect(computedOut["custom-unlisted"] == nil)

        // Inline color: purple is overridden by low-priority rule's color: green !important.
        let inline = try #require(result["inline"] as? [[String: Any]])
        #expect(inline.count == 1 && inline[0]["overridden"] as? Bool == true)

        let rules = try #require(result["rules"] as? [[String: Any]])
        #expect(rules.count == 2)
        // Highest priority rule comes first.
        #expect(rules[0]["selector"] as? String == ".btn.primary")
        #expect(rules[0]["source"] as? String == "inline <style>")
        #expect(rules[0]["line"] as? Int == 21)
        #expect(rules[0]["atRules"] as? [String] == ["@supports (display: flex)", "@container (min-width: 300px)"])
        let firstDecls = try #require(rules[0]["declarations"] as? [[String: Any]])
        #expect(firstDecls[0]["overridden"] as? Bool == true)
        #expect(firstDecls[1]["overridden"] == nil)
        #expect(firstDecls[1]["resolved"] as? String == "#2563eb")

        // Second rule is the lower-priority external sheet rule (token redacted).
        #expect(rules[1]["selector"] as? String == ".btn")
        #expect(rules[1]["source"] as? String == "https://cdn.example.com/theme.css?v=1&token=…")
        #expect(rules[1]["line"] as? Int == 10)
        #expect(rules[1]["atRules"] as? [String] == ["@layer base", "@media (min-width: 600px)"])
        let secondDecls = try #require(rules[1]["declarations"] as? [[String: Any]])
        #expect(secondDecls.count == 2) // disabled & parsedOk=false stripped
        #expect(secondDecls[0]["name"] as? String == "background-color" && secondDecls[0]["overridden"] as? Bool == true)
        #expect(secondDecls[1]["name"] as? String == "color" && secondDecls[1]["value"] as? String == "green" && secondDecls[1]["important"] as? Bool == true && secondDecls[1]["overridden"] == nil)

        // With includeUserAgent=true, the UA rule appears last with origin="user-agent".
        let withUA = MCPStyles.format(
            computed: computed,
            matched: matched,
            styleSheets: sheets,
            options: MCPStyles.Options(target: .selector(".btn.primary"), includeUserAgent: true),
            redactURL: MCPRedaction.url
        )
        let uaRules = try #require(withUA["rules"] as? [[String: Any]])
        #expect(uaRules.count == 3 && uaRules.last?["origin"] as? String == "user-agent")
    }

    @Test func varResolutionFallbackAndCycleProtection() {
        let vars = [
            "--a": "var(--b)",
            "--b": "#2563eb",
            "--loop1": "var(--loop2)",
            "--loop2": "var(--loop1)",
        ]
        #expect(MCPStyles.resolveVars("1px solid var(--a)", customProperties: vars) == "1px solid #2563eb")
        #expect(MCPStyles.resolveVars("var(--missing, rgb(1, 2, 3))", customProperties: vars) == "rgb(1, 2, 3)")
        #expect(MCPStyles.resolveVars("var(--missing, var(--b))", customProperties: vars) == "#2563eb")
        #expect(MCPStyles.resolveVars("none", customProperties: vars) == nil)
        // Cyclic custom properties terminate cleanly without crashing or looping.
        let cyclic = MCPStyles.resolveVars("var(--loop1, #000)", customProperties: vars)
        #expect(cyclic == "#000")
        let cyclicNoFallback = MCPStyles.resolveVars("var(--loop1)", customProperties: vars)
        #expect(cyclicNoFallback == "var(--loop2)" || cyclicNoFallback == nil)
    }

    @Test func shorthandOverridesPropertyFilterAndInheritedRules() throws {
        let computed: [String: Any] = [
            "computedStyle": [
                ["name": "padding-left", "value": "24px"],
                ["name": "padding-top", "value": "8px"],
                ["name": "color", "value": "rgb(10, 20, 30)"],
                ["name": "font-size", "value": "16px"],
            ]
        ]
        let matched: [String: Any] = [
            "matchedCSSRules": [
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "regular",
                        "selectorList": ["text": ".box"],
                        "style": [
                            "cssProperties": [
                                ["name": "padding", "value": "8px 16px", "range": ["startLine": 1]],
                                ["name": "padding-top", "value": "8px"],
                                ["name": "padding-right", "value": "16px"],
                                ["name": "padding-bottom", "value": "8px"],
                                ["name": "padding-left", "value": "16px"],
                                ["name": "border-radius", "value": "6px", "range": ["startLine": 2]],
                                ["name": "border-top-left-radius", "value": "6px"],
                                ["name": "border-top-right-radius", "value": "6px"],
                                ["name": "border-bottom-right-radius", "value": "6px"],
                                ["name": "border-bottom-left-radius", "value": "6px"],
                            ]
                        ],
                    ],
                ],
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "regular",
                        "selectorList": ["text": ".box.wide"],
                        "style": [
                            "cssProperties": [
                                ["name": "padding-left", "value": "24px", "range": ["startLine": 5]],
                            ]
                        ],
                    ],
                ],
            ],
            "inherited": [
                [
                    "matchedCSSRules": [
                        [
                            "matchingSelectors": [0],
                            "rule": [
                                "origin": "regular",
                                "selectorList": ["text": ".parent"],
                                "style": [
                                    "cssProperties": [
                                        ["name": "color", "value": "#0a141e", "range": ["startLine": 1]],
                                        ["name": "font-size", "value": "16px", "range": ["startLine": 2]],
                                    ]
                                ],
                            ],
                        ]
                    ]
                ],
                [
                    "matchedCSSRules": [
                        [
                            "matchingSelectors": [0],
                            "rule": [
                                "origin": "regular",
                                "selectorList": ["text": "body"],
                                "style": [
                                    "cssProperties": [
                                        ["name": "font-size", "value": "14px", "range": ["startLine": 0]],
                                    ]
                                ],
                            ],
                        ]
                    ]
                ],
            ],
        ]

        // Filtering by padding-left still surfaces the shorthand rule that sets it, without falsely
        // marking the shorthand overridden since top/right/bottom still apply.
        let filtered = MCPStyles.format(
            computed: computed,
            matched: matched,
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector(".box.wide"), properties: ["padding-left"])
        )
        let fComp = try #require(filtered["computed"] as? [String: String])
        #expect(fComp == ["padding-left": "24px"])
        let fRules = try #require(filtered["rules"] as? [[String: Any]])
        #expect(fRules.count == 2)
        let boxDecls = try #require(fRules[1]["declarations"] as? [[String: Any]])
        #expect(boxDecls.count == 1 && boxDecls[0]["name"] as? String == "padding" && boxDecls[0]["overridden"] == nil)

        // Non-prefix shorthand (border-radius) also matches when filtering by border-top-left-radius.
        let radiusFiltered = MCPStyles.format(
            computed: ["computedStyle": [["name": "border-top-left-radius", "value": "6px"]]],
            matched: matched,
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector(".box.wide"), properties: ["border-top-left-radius"])
        )
        let rRules = try #require(radiusFiltered["rules"] as? [[String: Any]])
        #expect(rRules.count == 1 && ((rRules[0]["declarations"] as? [[String: Any]])?.first?["name"] as? String == "border-radius"))

        // Inherited rules: closer ancestor wins, farther ancestor is marked overridden.
        let withInherited = MCPStyles.format(
            computed: computed,
            matched: matched,
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector(".box.wide"), includeInherited: true)
        )
        let inherited = try #require(withInherited["inherited"] as? [[String: Any]])
        #expect(inherited.count == 2)
        let bodyRules = try #require(inherited[1]["rules"] as? [[String: Any]])
        let bodyDecls = try #require(bodyRules[0]["declarations"] as? [[String: Any]])
        #expect(bodyDecls[0]["overridden"] as? Bool == true)
    }

    @Test func paginationPreservesOverrideStateAndEnforcesPayloadBudget() throws {
        // 5 rules setting color: rule 4 (highest) wins, rules 0..3 are overridden even when paginated.
        let rules: [[String: Any]] = (0..<5).map { idx in
            [
                "matchingSelectors": [0],
                "rule": [
                    "origin": "regular",
                    "selectorList": ["text": ".r-\(idx)", "range": ["startLine": idx]],
                    "style": ["cssProperties": [["name": "color", "value": "rgb(\(idx), 0, 0)", "range": ["startLine": idx]]]],
                ],
            ]
        }
        let page2 = MCPStyles.format(
            computed: ["computedStyle": [["name": "color", "value": "rgb(4, 0, 0)"]]],
            matched: ["matchedCSSRules": rules],
            styleSheets: [:],
            options: MCPStyles.Options(target: .ref("e-1"), offset: 1, limit: 2)
        )
        #expect(page2["ruleCount"] as? Int == 5)
        #expect(page2["truncated"] as? Bool == true)
        #expect(page2["nextOffset"] as? Int == 3)
        let slice = try #require(page2["rules"] as? [[String: Any]])
        #expect(slice.count == 2 && slice[0]["selector"] as? String == ".r-3")
        let decl = try #require((slice[0]["declarations"] as? [[String: Any]])?.first)
        #expect(decl["overridden"] as? Bool == true)

        // Huge rules list stays strictly within Cra's 195 KB budget (< 200 KB protocol cap).
        let hugeValue = String(repeating: "a", count: 1_900)
        let manyRules: [[String: Any]] = (0..<100).map { idx in
            [
                "matchingSelectors": [0],
                "rule": [
                    "origin": "regular",
                    "selectorList": ["text": ".huge-\(idx)"],
                    "style": [
                        "cssProperties": (0..<6).map { p in
                            ["name": "--p-\(idx)-\(p)", "value": hugeValue, "range": ["startLine": p]]
                        }
                    ],
                ],
            ]
        }
        let bounded = MCPStyles.format(
            computed: ["computedStyle": []],
            matched: ["matchedCSSRules": manyRules],
            styleSheets: [:],
            options: MCPStyles.Options(target: .ref("e-1"), limit: 100)
        )
        let bytes = try JSONSerialization.data(withJSONObject: bounded).count
        #expect(bytes <= MCPStyles.maxPayloadBytes)
        #expect(bounded["truncated"] as? Bool == true)
        #expect(bounded["contentTrust"] as? String == "untrusted")
    }

    @Test func importantLayersAndOriginsInvertCascadeOrder() throws {
        // CDP lists matchedCSSRules from lowest to highest normal priority:
        // UA -> @layer base -> @layer theme -> unlayered.
        let matched: [String: Any] = [
            "inlineStyle": [
                "cssProperties": [
                    ["name": "border-color", "value": "purple !important", "important": true, "range": ["startLine": 0]],
                ]
            ],
            "matchedCSSRules": [
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "user-agent",
                        "selectorList": ["text": "button"],
                        "style": ["cssProperties": [["name": "outline-style", "value": "solid !important", "important": true]]],
                    ],
                ],
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "regular",
                        "selectorList": ["text": ".btn", "range": ["startLine": 1]],
                        "layers": [["text": "base"]],
                        "style": [
                            "cssProperties": [
                                ["name": "color", "value": "red", "range": ["startLine": 2]],
                                ["name": "background-color", "value": "navy !important", "important": true, "range": ["startLine": 3]],
                                ["name": "border-color", "value": "teal !important", "important": true, "range": ["startLine": 4]],
                                ["name": "outline-style", "value": "none !important", "important": true, "range": ["startLine": 5]],
                            ]
                        ],
                    ],
                ],
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "regular",
                        "selectorList": ["text": ".btn", "range": ["startLine": 10]],
                        "layers": [["text": "theme"]],
                        "style": [
                            "cssProperties": [
                                ["name": "color", "value": "green", "range": ["startLine": 11]],
                                ["name": "background-color", "value": "orange !important", "important": true, "range": ["startLine": 12]],
                            ]
                        ],
                    ],
                ],
            ],
        ]

        let result = MCPStyles.format(
            computed: ["computedStyle": [["name": "color", "value": "green"]]],
            matched: matched,
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector(".btn"))
        )
        let rules = try #require(result["rules"] as? [[String: Any]])
        // Display order stays highest normal priority first: theme, then base.
        #expect(rules.count == 2)
        let themeDecls = Dictionary(uniqueKeysWithValues: try #require(rules[0]["declarations"] as? [[String: Any]]).map { ($0["name"] as! String, $0) })
        let baseDecls = Dictionary(uniqueKeysWithValues: try #require(rules[1]["declarations"] as? [[String: Any]]).map { ($0["name"] as! String, $0) })
        let inlineDecls = Dictionary(uniqueKeysWithValues: try #require(result["inline"] as? [[String: Any]]).map { ($0["name"] as! String, $0) })

        // Normal: theme beats base.
        #expect(themeDecls["color"]?["overridden"] == nil)
        #expect(baseDecls["color"]?["overridden"] as? Bool == true)
        // !important: earlier layer (base) beats later layer (theme), while inline !important beats layered !important.
        #expect(baseDecls["background-color"]?["overridden"] == nil)
        #expect(themeDecls["background-color"]?["overridden"] as? Bool == true)
        #expect(inlineDecls["border-color"]?["overridden"] == nil)
        #expect(baseDecls["border-color"]?["overridden"] as? Bool == true)
        // UA !important still beats author !important even when includeUserAgent is false.
        #expect(baseDecls["outline-style"]?["overridden"] as? Bool == true)
    }

    @Test func ancestorCascadeResolvesPerAncestorWithoutChildVars() throws {
        // Parent sets normal color using var(--tone); grandparent sets !important color.
        // Child overrides --tone to blue, which must not leak into parent's rendered declaration.
        let matched: [String: Any] = [
            "inherited": [
                [
                    "matchedCSSRules": [
                        [
                            "matchingSelectors": [0],
                            "rule": [
                                "origin": "regular",
                                "selectorList": ["text": ".parent"],
                                "style": [
                                    "cssProperties": [
                                        ["name": "--tone", "value": "red", "range": ["startLine": 1]],
                                        ["name": "color", "value": "var(--tone)", "range": ["startLine": 2]],
                                        ["name": "font-family", "value": "var(--font, serif)", "range": ["startLine": 3]],
                                    ]
                                ],
                            ],
                        ]
                    ]
                ],
                [
                    "matchedCSSRules": [
                        [
                            "matchingSelectors": [0],
                            "rule": [
                                "origin": "regular",
                                "selectorList": ["text": ".grandparent"],
                                "style": [
                                    "cssProperties": [
                                        ["name": "color", "value": "red !important", "important": true, "range": ["startLine": 1]],
                                    ]
                                ],
                            ],
                        ]
                    ]
                ],
            ]
        ]

        let result = MCPStyles.format(
            computed: ["computedStyle": [["name": "--tone", "value": "blue"], ["name": "color", "value": "red"]]],
            matched: matched,
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector(".child"), includeInherited: true)
        )
        let inherited = try #require(result["inherited"] as? [[String: Any]])
        #expect(inherited.count == 2)
        let parentDecls = Dictionary(uniqueKeysWithValues: try #require(((inherited[0]["rules"] as? [[String: Any]])?.first?["declarations"] as? [[String: Any]])).map { ($0["name"] as! String, $0) })
        let grandDecls = try #require(((inherited[1]["rules"] as? [[String: Any]])?.first?["declarations"] as? [[String: Any]]))
        // Parent's normal color beats grandparent's !important color.
        #expect(parentDecls["color"]?["overridden"] == nil)
        #expect(grandDecls[0]["overridden"] as? Bool == true)
        // Inherited declarations omit `resolved` so child custom properties never misreport ancestor values.
        #expect(parentDecls["color"]?["resolved"] == nil)
        #expect(parentDecls["font-family"]?["resolved"] == nil)
    }

    @Test func borderShorthandDoesNotOverrideBorderRadius() throws {
        let matched: [String: Any] = [
            "matchedCSSRules": [
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "regular",
                        "selectorList": ["text": ".card"],
                        "style": [
                            "cssProperties": [
                                ["name": "border-radius", "value": "8px", "range": ["startLine": 1]],
                                ["name": "border-top-left-radius", "value": "8px"],
                                ["name": "border-top-right-radius", "value": "8px"],
                                ["name": "border-bottom-right-radius", "value": "8px"],
                                ["name": "border-bottom-left-radius", "value": "8px"],
                                ["name": "border", "value": "1px solid black", "range": ["startLine": 2]],
                                ["name": "border-top-width", "value": "1px"],
                                ["name": "border-right-width", "value": "1px"],
                                ["name": "border-bottom-width", "value": "1px"],
                                ["name": "border-left-width", "value": "1px"],
                                ["name": "border-top-style", "value": "solid"],
                                ["name": "border-right-style", "value": "solid"],
                                ["name": "border-bottom-style", "value": "solid"],
                                ["name": "border-left-style", "value": "solid"],
                                ["name": "border-top-color", "value": "black"],
                                ["name": "border-right-color", "value": "black"],
                                ["name": "border-bottom-color", "value": "black"],
                                ["name": "border-left-color", "value": "black"],
                            ]
                        ],
                    ],
                ]
            ]
        ]

        let result = MCPStyles.format(
            computed: ["computedStyle": [["name": "border-top-left-radius", "value": "8px"]]],
            matched: matched,
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector(".card"))
        )
        let decls = try #require(((result["rules"] as? [[String: Any]])?.first?["declarations"] as? [[String: Any]]))
        #expect(decls.count == 2)
        #expect(decls[0]["name"] as? String == "border-radius" && decls[0]["overridden"] == nil)
        #expect(decls[1]["name"] as? String == "border" && decls[1]["overridden"] == nil)

        // Shorthands like grid, font-variant and overscroll-behavior match their expanded longhands.
        let extraMatched: [String: Any] = [
            "matchedCSSRules": [
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "regular",
                        "selectorList": ["text": ".layout"],
                        "style": [
                            "cssProperties": [
                                ["name": "grid", "value": "1fr / 2fr", "range": ["startLine": 1]],
                                ["name": "grid-template-rows", "value": "1fr"],
                                ["name": "grid-template-columns", "value": "2fr"],
                                ["name": "font-variant", "value": "small-caps", "range": ["startLine": 2]],
                                ["name": "font-variant-caps", "value": "small-caps"],
                                ["name": "overscroll-behavior", "value": "contain", "range": ["startLine": 3]],
                                ["name": "overscroll-behavior-x", "value": "contain"],
                                ["name": "overscroll-behavior-y", "value": "contain"],
                            ]
                        ],
                    ],
                ]
            ]
        ]
        for (prop, expectedShorthand) in [
            ("grid-template-columns", "grid"),
            ("font-variant-caps", "font-variant"),
            ("overscroll-behavior-y", "overscroll-behavior"),
        ] {
            let filtered = MCPStyles.format(
                computed: ["computedStyle": [[ "name": prop, "value": "x" ]]],
                matched: extraMatched,
                styleSheets: [:],
                options: MCPStyles.Options(target: .selector(".layout"), properties: [prop])
            )
            let fDecls = try #require(((filtered["rules"] as? [[String: Any]])?.first?["declarations"] as? [[String: Any]]))
            #expect(fDecls.count == 1 && fDecls[0]["name"] as? String == expectedShorthand)
        }
    }

    @Test func varResolutionSkipsStringsCommentsAndIdentifierPrefixes() {
        let vars = ["--a": "red"]
        #expect(MCPStyles.resolveVars("\"var(--missing, hello)\"", customProperties: vars) == nil)
        #expect(MCPStyles.resolveVars("'var(--a)'", customProperties: vars) == nil)
        #expect(MCPStyles.resolveVars("/* var(--a) */ 10px", customProperties: vars) == nil)
        #expect(MCPStyles.resolveVars("my-var(--a)", customProperties: vars) == nil)
        #expect(MCPStyles.resolveVars("var(--missing, \"a, b)\")", customProperties: vars) == "\"a, b)\"")
        #expect(MCPStyles.resolveVars("\"escaped \\\"var(--a)\\\"\" var(--a)", customProperties: vars) == "\"escaped \\\"var(--a)\\\"\" red")
    }

    @Test func oversizedInlineAndSingleRuleStayBoundedAndAdvancePagination() throws {
        let huge = String(repeating: "x", count: 1_900)
        // 115 oversized inline declarations must be trimmed under 195 KB instead of failing the 200 KB cap.
        let inlineProps: [[String: Any]] = (0..<115).map { idx in
            ["name": "--inline-\(idx)", "value": huge, "range": ["startLine": 0]]
        }
        let inlineBounded = MCPStyles.format(
            computed: ["computedStyle": []],
            matched: ["inlineStyle": ["cssProperties": inlineProps]],
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector("#big-inline"))
        )
        #expect(try JSONSerialization.data(withJSONObject: inlineBounded).count <= MCPStyles.maxPayloadBytes)
        #expect(inlineBounded["truncated"] as? Bool == true)
        #expect(inlineBounded["note"] != nil)

        // A single rule larger than the 195 KB budget trims its declarations so pagination still advances.
        let hugeRuleProps: [[String: Any]] = (0..<120).map { idx in
            ["name": "--rule-\(idx)", "value": huge, "range": ["startLine": idx]]
        }
        let matched: [String: Any] = [
            "matchedCSSRules": [
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "regular",
                        "selectorList": ["text": ".second"],
                        "style": ["cssProperties": [["name": "color", "value": "blue", "range": ["startLine": 1]]]],
                    ],
                ],
                [
                    "matchingSelectors": [0],
                    "rule": [
                        "origin": "regular",
                        "selectorList": ["text": ".giant"],
                        "style": ["cssProperties": hugeRuleProps],
                    ],
                ],
            ]
        ]
        let page0 = MCPStyles.format(
            computed: ["computedStyle": []],
            matched: matched,
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector(".giant"), offset: 0, limit: 1)
        )
        #expect(try JSONSerialization.data(withJSONObject: page0).count <= MCPStyles.maxPayloadBytes)
        let page0Rules = try #require(page0["rules"] as? [[String: Any]])
        #expect(page0Rules.count == 1 && page0Rules[0]["selector"] as? String == ".giant")
        #expect(page0Rules[0]["declarationsTruncated"] as? Bool == true)
        #expect(page0["nextOffset"] as? Int == 1)

        let page1 = MCPStyles.format(
            computed: ["computedStyle": []],
            matched: matched,
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector(".giant"), offset: 1, limit: 1)
        )
        let page1Rules = try #require(page1["rules"] as? [[String: Any]])
        #expect(page1Rules.count == 1 && page1Rules[0]["selector"] as? String == ".second")
        #expect(page1["nextOffset"] == nil)
    }
}
