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
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "box": 1]) == "box must be true or false.")
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "box": "yes"]) == "box must be true or false.")
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "box": true]) == nil)
        #expect(MCPStyles.problem(arguments: ["selector": "#a", "box": false]) == nil)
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
            "box": true,
        ])
        #expect(parsed == MCPStyles.Options(
            target: .selector("#cta"),
            properties: ["color", "--BrandBg", "-webkit-line-clamp"],
            includeInherited: true,
            includeUserAgent: true,
            offset: 2,
            limit: 10,
            box: true
        ))
        #expect(MCPStyles.parse(["selector": "#cta"])?.box == false)
        #expect(MCPStyles.parse(["selector": "#cta", "box": false])?.box == false)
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

    @Test func boxModelParsingTransformsNegativeMarginsAndCollapsedBoxes() throws {
        func rectQuad(x: Double, y: Double, w: Double, h: Double) -> [Double] {
            [x, y, x + w, y, x + w, y + h, x, y + h]
        }
        func transformQuad(_ quad: [Double], tx: Double, ty: Double, sx: Double, sy: Double, angleDeg: Double) -> [Double] {
            let rad = angleDeg * .pi / 180.0
            let c = cos(rad), s = sin(rad)
            var out: [Double] = []
            for i in stride(from: 0, to: 8, by: 2) {
                let px = quad[i] * sx
                let py = quad[i + 1] * sy
                out.append(tx + px * c - py * s)
                out.append(ty + px * s + py * c)
            }
            return out
        }
        func boxResponse(content: [Any], padding: [Any], border: [Any], margin: [Any], width: Int = 999, height: Int = 999) -> [String: Any] {
            ["model": ["content": content, "padding": padding, "border": border, "margin": margin, "width": width, "height": height]]
        }

        // 1. Axis-aligned box with fractional CSS pixels, negative viewport coordinates, and ignored integer width/height.
        let axisAligned = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: -12.346, y: -4.001, w: 100.334, h: 40.256),
            padding: rectQuad(x: -20.346, y: -8.001, w: 112.334, h: 52.256),
            border: rectQuad(x: -22.346, y: -9.001, w: 118.334, h: 55.256),
            margin: rectQuad(x: -22.346, y: -19.001, w: 128.334, h: 70.256)
        )))
        #expect(axisAligned == MCPStyles.BoxModel(
            x: -22.35,
            y: -9,
            width: 118.33,
            height: 55.26,
            padding: MCPStyles.BoxEdges(top: 4, right: 4, bottom: 8, left: 8),
            border: MCPStyles.BoxEdges(top: 1, right: 4, bottom: 2, left: 2),
            margin: MCPStyles.BoxEdges(top: 10, right: 10, bottom: 5, left: 0)
        ))

        // 2. Negative-zero normalization to +0.0 across parse and rendered().
        let negZero = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: -0.001, y: -0.002, w: 50, h: 20),
            padding: rectQuad(x: -0.001, y: -0.002, w: 50, h: 20),
            border: rectQuad(x: -0.001, y: -0.002, w: 50, h: 20),
            margin: rectQuad(x: -0.001, y: -0.002, w: 50, h: 20)
        )))
        #expect(negZero.x == 0 && negZero.x.sign == .plus)
        #expect(negZero.y == 0 && negZero.y.sign == .plus)
        let manualNegZero = MCPStyles.BoxModel(
            x: -0.0, y: -0.0, width: -0.0, height: -0.0,
            padding: MCPStyles.BoxEdges(top: -0.0, right: -0.0, bottom: -0.0, left: -0.0),
            border: .zero, margin: .zero
        )
        let renderedNegZero = try #require(manualNegZero.rendered())
        let negZeroJSON = String(decoding: try JSONSerialization.data(withJSONObject: renderedNegZero), as: UTF8.self)
        #expect(!negZeroJSON.contains("-0"))

        // 3. rotate(45deg) preserves exact edge thicknesses rather than inflating by sqrt(2).
        let baseContent = rectQuad(x: 0, y: 0, w: 100, h: 40)
        let basePadding = rectQuad(x: -16, y: -4, w: 124, h: 56) // padding t:4 r:8 b:12 l:16
        let baseBorder = rectQuad(x: -20, y: -5, w: 130, h: 60)  // border  t:1 r:2 b:3 l:4
        let baseMargin = rectQuad(x: -40, y: -10, w: 160, h: 80) // margin  t:5 r:10 b:15 l:20
        let rot45 = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: transformQuad(baseContent, tx: 200, ty: 150, sx: 1, sy: 1, angleDeg: 45),
            padding: transformQuad(basePadding, tx: 200, ty: 150, sx: 1, sy: 1, angleDeg: 45),
            border: transformQuad(baseBorder, tx: 200, ty: 150, sx: 1, sy: 1, angleDeg: 45),
            margin: transformQuad(baseMargin, tx: 200, ty: 150, sx: 1, sy: 1, angleDeg: 45)
        )))
        #expect(rot45.padding == MCPStyles.BoxEdges(top: 4, right: 8, bottom: 12, left: 16))
        #expect(rot45.border == MCPStyles.BoxEdges(top: 1, right: 2, bottom: 3, left: 4))
        #expect(rot45.margin == MCPStyles.BoxEdges(top: 5, right: 10, bottom: 15, left: 20))
        // Rotated border AABB side length = (130 + 60) / sqrt(2) = 134.35
        #expect(rot45.width == 134.35 && rot45.height == 134.35)

        // 4. scale(2) reports viewport-scaled CSS pixels matching width/height.
        let scaled2 = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: transformQuad(baseContent, tx: 10, ty: 20, sx: 2, sy: 2, angleDeg: 0),
            padding: transformQuad(basePadding, tx: 10, ty: 20, sx: 2, sy: 2, angleDeg: 0),
            border: transformQuad(baseBorder, tx: 10, ty: 20, sx: 2, sy: 2, angleDeg: 0),
            margin: transformQuad(baseMargin, tx: 10, ty: 20, sx: 2, sy: 2, angleDeg: 0)
        )))
        #expect(scaled2.width == 260 && scaled2.height == 120)
        #expect(scaled2.padding == MCPStyles.BoxEdges(top: 8, right: 16, bottom: 24, left: 32))
        #expect(scaled2.border == MCPStyles.BoxEdges(top: 2, right: 4, bottom: 6, left: 8))
        #expect(scaled2.margin == MCPStyles.BoxEdges(top: 10, right: 20, bottom: 30, left: 40))

        // 5. Mirror transform scale(-1, 1), non-uniform scale(2, 0.5), and skew keep edges decoupled.
        let mirrored = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: transformQuad(baseContent, tx: 300, ty: 50, sx: -1, sy: 1, angleDeg: 0),
            padding: transformQuad(basePadding, tx: 300, ty: 50, sx: -1, sy: 1, angleDeg: 0),
            border: transformQuad(baseBorder, tx: 300, ty: 50, sx: -1, sy: 1, angleDeg: 0),
            margin: transformQuad(baseMargin, tx: 300, ty: 50, sx: -1, sy: 1, angleDeg: 0)
        )))
        #expect(mirrored.padding == MCPStyles.BoxEdges(top: 4, right: 8, bottom: 12, left: 16))
        #expect(mirrored.border == MCPStyles.BoxEdges(top: 1, right: 2, bottom: 3, left: 4))
        #expect(mirrored.margin == MCPStyles.BoxEdges(top: 5, right: 10, bottom: 15, left: 20))

        let nonUniform = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: transformQuad(baseContent, tx: 10, ty: 20, sx: 2, sy: 0.5, angleDeg: 0),
            padding: transformQuad(basePadding, tx: 10, ty: 20, sx: 2, sy: 0.5, angleDeg: 0),
            border: transformQuad(baseBorder, tx: 10, ty: 20, sx: 2, sy: 0.5, angleDeg: 0),
            margin: transformQuad(baseMargin, tx: 10, ty: 20, sx: 2, sy: 0.5, angleDeg: 0)
        )))
        #expect(nonUniform.width == 260 && nonUniform.height == 30)
        #expect(nonUniform.padding == MCPStyles.BoxEdges(top: 2, right: 16, bottom: 6, left: 32))

        // Skewed horizontally by x' = x + y (45deg shear): top/bottom remain exact and left/right reflect perpendicular edge gap.
        func skewXQuad(_ quad: [Double], k: Double) -> [Double] {
            stride(from: 0, to: 8, by: 2).flatMap { i in [quad[i] + k * quad[i + 1], quad[i + 1]] }
        }
        let skewed = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: skewXQuad(baseContent, k: 1),
            padding: skewXQuad(basePadding, k: 1),
            border: skewXQuad(baseBorder, k: 1),
            margin: skewXQuad(baseMargin, k: 1)
        )))
        #expect(skewed.padding.top == 4 && skewed.padding.bottom == 12)
        #expect(skewed.padding.left == 11.31 && skewed.padding.right == 5.66)

        // 6. Negative margins, including huge negative margin inverting the margin quad completely.
        let negMargin = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: 100, y: 100, w: 100, h: 40),
            padding: rectQuad(x: 100, y: 100, w: 100, h: 40),
            border: rectQuad(x: 100, y: 100, w: 100, h: 40),
            // margin: top -10, right -80, bottom -60, left -70 -> inverted quad!
            margin: [170, 110, 120, 110, 120, 80, 170, 80]
        )))
        #expect(negMargin.margin == MCPStyles.BoxEdges(top: -10, right: -80, bottom: -60, left: -70))
        #expect(negMargin.padding == .zero && negMargin.border == .zero)

        // 7. 0x0 and 1D collapsed boxes: zero/unrotated non-negative 0x0 margins succeed, while
        // rotated or inverted 0x0 margin quads omit margin rather than guessing wrong directions.
        let zeroWithZeroMargin = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: 50, y: 80, w: 0, h: 0),
            padding: rectQuad(x: 50, y: 80, w: 0, h: 0),
            border: rectQuad(x: 50, y: 80, w: 0, h: 0),
            margin: rectQuad(x: 50, y: 80, w: 0, h: 0)
        )))
        #expect(zeroWithZeroMargin == MCPStyles.BoxModel(
            x: 50, y: 80, width: 0, height: 0,
            padding: .zero, border: .zero, margin: .zero
        ))

        let zeroWithPositiveMargin = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: 50, y: 80, w: 0, h: 0),
            padding: rectQuad(x: 50, y: 80, w: 0, h: 0),
            border: rectQuad(x: 50, y: 80, w: 0, h: 0),
            margin: rectQuad(x: 10, y: 70, w: 60, h: 40) // top:10, right:20, bottom:30, left:40
        )))
        #expect(zeroWithPositiveMargin == MCPStyles.BoxModel(
            x: 50, y: 80, width: 0, height: 0,
            padding: .zero, border: .zero,
            margin: MCPStyles.BoxEdges(top: 10, right: 20, bottom: 30, left: 40)
        ))

        let zeroRotated90 = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: 20, y: 0, w: 0, h: 0),
            padding: rectQuad(x: 20, y: 0, w: 0, h: 0),
            border: rectQuad(x: 20, y: 0, w: 0, h: 0),
            margin: transformQuad(rectQuad(x: -20, y: -20, w: 40, h: 40), tx: 20, ty: 0, sx: 1, sy: 1, angleDeg: 90)
        )))
        #expect(zeroRotated90 == MCPStyles.BoxModel(
            x: 20, y: 0, width: 0, height: 0,
            padding: .zero, border: .zero, margin: nil
        ))

        let zeroRotated45 = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: 20, y: 0, w: 0, h: 0),
            padding: rectQuad(x: 20, y: 0, w: 0, h: 0),
            border: rectQuad(x: 20, y: 0, w: 0, h: 0),
            margin: transformQuad(rectQuad(x: -20, y: -20, w: 40, h: 40), tx: 20, ty: 0, sx: 1, sy: 1, angleDeg: 45)
        )))
        #expect(zeroRotated45.margin == nil)

        let zeroInvertedMargin = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: 50, y: 80, w: 0, h: 0),
            padding: rectQuad(x: 50, y: 80, w: 0, h: 0),
            border: rectQuad(x: 50, y: 80, w: 0, h: 0),
            // Indistinguishable from rotate(180deg) + positive margin: 20px on 0x0 quads.
            margin: [70, 100, 30, 100, 30, 60, 70, 60]
        )))
        #expect(zeroInvertedMargin.margin == nil)

        let zeroShiftedMargin = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: 50, y: 80, w: 0, h: 0),
            padding: rectQuad(x: 50, y: 80, w: 0, h: 0),
            border: rectQuad(x: 50, y: 80, w: 0, h: 0),
            margin: rectQuad(x: 60, y: 80, w: 20, h: 10)
        )))
        #expect(zeroShiftedMargin.margin == nil)

        // 1D unrotated horizontal collapsed box keeps exact margins (including signed left/right).
        let oneDHorizAxisAligned = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: 0, y: 100, w: 60, h: 0),
            padding: rectQuad(x: -12, y: 100, w: 80, h: 0),
            border: rectQuad(x: -12, y: 100, w: 80, h: 0),
            margin: rectQuad(x: -2, y: 90, w: 65, h: 30) // top:10, right:-5, bottom:20, left:-10
        )))
        #expect(oneDHorizAxisAligned.padding == MCPStyles.BoxEdges(top: 0, right: 8, bottom: 0, left: 12))
        #expect(oneDHorizAxisAligned.margin == MCPStyles.BoxEdges(top: 10, right: -5, bottom: 20, left: -10))

        // 1D rotated/mirrored horizontal box: margins along the surviving axis succeed, while
        // ambiguous perpendicular margins (e.g., scaleX(-1) + margin: 20px) are omitted.
        let oneDHorizRotatedSameAxis = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: transformQuad(rectQuad(x: 0, y: 0, w: 60, h: 0), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 45),
            padding: transformQuad(rectQuad(x: -12, y: 0, w: 80, h: 0), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 45),
            border: transformQuad(rectQuad(x: -12, y: 0, w: 80, h: 0), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 45),
            margin: transformQuad(rectQuad(x: -22, y: 0, w: 105, h: 0), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 45)
        )))
        #expect(oneDHorizRotatedSameAxis.padding == MCPStyles.BoxEdges(top: 0, right: 8, bottom: 0, left: 12))
        #expect(oneDHorizRotatedSameAxis.margin == MCPStyles.BoxEdges(top: 0, right: 15, bottom: 0, left: 10))

        let oneDHorizMirrored = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: transformQuad(rectQuad(x: 0, y: 50, w: 100, h: 0), tx: 100, ty: 0, sx: -1, sy: 1, angleDeg: 0),
            padding: transformQuad(rectQuad(x: 0, y: 50, w: 100, h: 0), tx: 100, ty: 0, sx: -1, sy: 1, angleDeg: 0),
            border: transformQuad(rectQuad(x: 0, y: 50, w: 100, h: 0), tx: 100, ty: 0, sx: -1, sy: 1, angleDeg: 0),
            margin: transformQuad(rectQuad(x: -20, y: 30, w: 140, h: 40), tx: 100, ty: 0, sx: -1, sy: 1, angleDeg: 0)
        )))
        #expect(oneDHorizMirrored.width == 100 && oneDHorizMirrored.height == 0)
        #expect(oneDHorizMirrored.margin == nil)

        let oneDHorizRotatedPerp = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: transformQuad(rectQuad(x: 0, y: 0, w: 60, h: 0), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 45),
            padding: transformQuad(rectQuad(x: -12, y: 0, w: 80, h: 0), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 45),
            border: transformQuad(rectQuad(x: -12, y: 0, w: 80, h: 0), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 45),
            margin: transformQuad(rectQuad(x: -12, y: -10, w: 80, h: 30), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 45)
        )))
        #expect(oneDHorizRotatedPerp.margin == nil)

        // 1D vertical collapsed boxes (unrotated, rotated same-axis, and mirrored perpendicular).
        let oneDVertAxisAligned = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: rectQuad(x: 100, y: 0, w: 0, h: 60),
            padding: rectQuad(x: 100, y: 0, w: 0, h: 60),
            border: rectQuad(x: 100, y: 0, w: 0, h: 60),
            margin: rectQuad(x: 95, y: 10, w: 15, h: 45) // top:-10, right:10, bottom:-5, left:5
        )))
        #expect(oneDVertAxisAligned.margin == MCPStyles.BoxEdges(top: -10, right: 10, bottom: -5, left: 5))

        let oneDVertRotatedSameAxis = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: transformQuad(rectQuad(x: 0, y: 0, w: 0, h: 60), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 30),
            padding: transformQuad(rectQuad(x: 0, y: 0, w: 0, h: 60), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 30),
            border: transformQuad(rectQuad(x: 0, y: 0, w: 0, h: 60), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 30),
            margin: transformQuad(rectQuad(x: 0, y: -15, w: 0, h: 90), tx: 100, ty: 100, sx: 1, sy: 1, angleDeg: 30)
        )))
        #expect(oneDVertRotatedSameAxis.margin == MCPStyles.BoxEdges(top: 15, right: 0, bottom: 15, left: 0))

        let oneDVertMirrored = try #require(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(
            content: transformQuad(rectQuad(x: 50, y: 0, w: 0, h: 60), tx: 0, ty: 60, sx: 1, sy: -1, angleDeg: 0),
            padding: transformQuad(rectQuad(x: 50, y: 0, w: 0, h: 60), tx: 0, ty: 60, sx: 1, sy: -1, angleDeg: 0),
            border: transformQuad(rectQuad(x: 50, y: 0, w: 0, h: 60), tx: 0, ty: 60, sx: 1, sy: -1, angleDeg: 0),
            margin: transformQuad(rectQuad(x: 30, y: -20, w: 40, h: 100), tx: 0, ty: 60, sx: 1, sy: -1, angleDeg: 0)
        )))
        #expect(oneDVertMirrored.margin == nil)

        // 8. Invalid inputs rejected cleanly without throwing or returning NaN/Inf.
        let validQuad: [Any] = rectQuad(x: 0, y: 0, w: 10, h: 10)
        #expect(MCPStyles.BoxModel.parse(getBoxModel: [:]) == nil)
        #expect(MCPStyles.BoxModel.parse(getBoxModel: ["model": ["content": validQuad, "padding": validQuad, "border": validQuad]]) == nil)
        #expect(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(content: [0, 0, 10, 0, 10, 10, 0], padding: validQuad, border: validQuad, margin: validQuad)) == nil)
        #expect(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(content: [0, 0, 10, 0, 10, 10, 0, 10, 99], padding: validQuad, border: validQuad, margin: validQuad)) == nil)
        #expect(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(content: [0, 0, true, 0, 10, 10, 0, 10] as [Any], padding: validQuad, border: validQuad, margin: validQuad)) == nil)
        #expect(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(content: [0, 0, "10", 0, 10, 10, 0, 10] as [Any], padding: validQuad, border: validQuad, margin: validQuad)) == nil)
        #expect(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(content: [0, 0, Double.nan, 0, 10, 10, 0, 10], padding: validQuad, border: validQuad, margin: validQuad)) == nil)
        #expect(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(content: validQuad, padding: validQuad, border: [0, 0, Double.infinity, 0, 10, 10, 0, 10], margin: validQuad)) == nil)
        #expect(MCPStyles.BoxModel.parse(getBoxModel: boxResponse(content: validQuad, padding: validQuad, border: [-1e308, 0, 1e308, 0, 1e308, 10, -1e308, 10], margin: validQuad)) == nil)
        #expect(MCPStyles.BoxEdges(top: .nan, right: 0, bottom: 0, left: 0).rendered() == nil)
        #expect(MCPStyles.BoxModel(x: 0, y: 0, width: -1, height: 10, padding: .zero, border: .zero, margin: .zero).rendered() == nil)
        #expect(MCPStyles.BoxModel(x: 0, y: 0, width: 0, height: 0, padding: .zero, border: .zero, margin: MCPStyles.BoxEdges(top: .nan, right: 0, bottom: 0, left: 0)).rendered() == nil)
    }

    @Test func formatBoxInclusionFilteringUnavailableAndBudgetSurvival() throws {
        let computed: [String: Any] = [
            "computedStyle": [
                ["name": "color", "value": "rgb(0, 0, 0)"],
                ["name": "display", "value": "block"],
            ]
        ]
        let sampleBox = MCPStyles.BoxModel(
            x: 16, y: 24, width: 120, height: 40,
            padding: MCPStyles.BoxEdges(top: 4, right: 8, bottom: 4, left: 20),
            border: MCPStyles.BoxEdges(top: 1, right: 1, bottom: 1, left: 1),
            margin: MCPStyles.BoxEdges(top: 0, right: 0, bottom: 12, left: 0)
        )

        // 1. box=false omits box, boxUnavailable, and note even if a BoxModel is supplied.
        let omitted = MCPStyles.format(
            computed: computed,
            matched: [:],
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector("#btn"), box: false),
            box: sampleBox
        )
        #expect(omitted["box"] == nil)
        #expect(omitted["boxUnavailable"] == nil)
        #expect(omitted["note"] == nil)

        // 2. box=true with properties filter preserves box in full.
        let filteredWithBox = MCPStyles.format(
            computed: computed,
            matched: [:],
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector("#btn"), properties: ["color"], box: true),
            box: sampleBox
        )
        #expect((filteredWithBox["computed"] as? [String: String]) == ["color": "rgb(0, 0, 0)"])
        let renderedBox = try #require(filteredWithBox["box"] as? [String: Any])
        #expect(renderedBox["x"] as? Double == 16 && renderedBox["width"] as? Double == 120)
        #expect((renderedBox["padding"] as? [String: Any])?["left"] as? Double == 20)
        #expect(filteredWithBox["boxUnavailable"] == nil)
        #expect(filteredWithBox["note"] == nil)

        // 3. box=true with box=nil emits boxUnavailable and unavailableBoxNote without failing.
        let unavailable = MCPStyles.format(
            computed: ["computedStyle": [["name": "display", "value": "none"]]],
            matched: [:],
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector("#hidden"), box: true),
            box: nil
        )
        #expect(unavailable["box"] == nil)
        #expect(unavailable["boxUnavailable"] as? Bool == true)
        #expect(unavailable["note"] as? String == MCPStyles.unavailableBoxNote)
        #expect(unavailable["truncated"] == nil)

        // 4. Budget trimming keeps box intact, and joins unavailableBoxNote + budget note when both apply.
        let huge = String(repeating: "a", count: 1_900)
        let manyRules: [[String: Any]] = (0..<100).map { idx in
            [
                "matchingSelectors": [0],
                "rule": [
                    "origin": "regular",
                    "selectorList": ["text": ".huge-\(idx)"],
                    "style": ["cssProperties": (0..<6).map { p in ["name": "--p-\(idx)-\(p)", "value": huge, "range": ["startLine": p]] }],
                ],
            ]
        }
        let budgetWithBox = MCPStyles.format(
            computed: computed,
            matched: ["matchedCSSRules": manyRules],
            styleSheets: [:],
            options: MCPStyles.Options(target: .ref("e-1"), limit: 100, box: true),
            box: sampleBox
        )
        #expect(try JSONSerialization.data(withJSONObject: budgetWithBox).count <= MCPStyles.maxPayloadBytes)
        #expect(budgetWithBox["truncated"] as? Bool == true)
        #expect((budgetWithBox["box"] as? [String: Any])?["width"] as? Double == 120)
        #expect(budgetWithBox["note"] as? String == "Output was trimmed to stay under Cra's 200 KB limit. Pass properties or a smaller limit.")

        let limitPaginatedUnavailable = MCPStyles.format(
            computed: computed,
            matched: ["matchedCSSRules": Array(manyRules.prefix(2))],
            styleSheets: [:],
            options: MCPStyles.Options(target: .ref("e-1"), limit: 1, box: true),
            box: nil
        )
        #expect(limitPaginatedUnavailable["truncated"] as? Bool == true)
        #expect(limitPaginatedUnavailable["nextOffset"] as? Int == 1)
        #expect(limitPaginatedUnavailable["boxUnavailable"] as? Bool == true)
        #expect(limitPaginatedUnavailable["note"] as? String == MCPStyles.unavailableBoxNote)

        let zeroRotatedBox = MCPStyles.BoxModel(
            x: 20, y: 0, width: 0, height: 0,
            padding: .zero, border: .zero, margin: nil
        )
        let omittedMarginResult = MCPStyles.format(
            computed: computed,
            matched: [:],
            styleSheets: [:],
            options: MCPStyles.Options(target: .selector("#z90"), box: true),
            box: zeroRotatedBox
        )
        let renderedOmitted = try #require(omittedMarginResult["box"] as? [String: Any])
        #expect(renderedOmitted["width"] as? Double == 0 && renderedOmitted["height"] as? Double == 0)
        #expect(renderedOmitted["margin"] == nil)
        #expect(omittedMarginResult["boxUnavailable"] == nil)
        #expect(omittedMarginResult["note"] as? String == MCPStyles.ambiguousMarginNote)

        let budgetUnavailable = MCPStyles.format(
            computed: computed,
            matched: ["matchedCSSRules": manyRules],
            styleSheets: [:],
            options: MCPStyles.Options(target: .ref("e-1"), limit: 100, box: true),
            box: nil
        )
        #expect(try JSONSerialization.data(withJSONObject: budgetUnavailable).count <= MCPStyles.maxPayloadBytes)
        #expect(budgetUnavailable["truncated"] as? Bool == true)
        #expect(budgetUnavailable["boxUnavailable"] as? Bool == true)
        #expect(budgetUnavailable["note"] as? String == MCPStyles.unavailableBoxNote + " Output was trimmed to stay under Cra's 200 KB limit. Pass properties or a smaller limit.")
    }
}
