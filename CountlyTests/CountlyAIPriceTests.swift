//
//  CountlyAIPriceTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// The price rules of AI observability: the name a model is looked up with, the price table, the prices of the app and
/// the parts of a cost. Ports of the price tests of the other Countly SDKs, so that every SDK sends the same cost for
/// the same call.
class CountlyAIPriceTests: XCTestCase {
    /// A model, the prices the app set in their order (input and output rate), and the rates the model is priced with.
    private struct PriceCase {
        let model: String
        let own: [(String, [Double])]
        let expected: [Double]?
    }

    /// The input tokens of a call, those of them read from the cache, and the marker and the fields of its cost.
    private struct CostCase {
        let input: Double
        let cacheRead: Double?
        let priced: String
        let fields: [String]
    }

    /// Model keys lose vendor and region prefixes and version suffixes.
    func test_modelKeys_loseVendorAndRegionPrefixesAndVersionSuffixes() {
        let cases = [
            ("gpt-4o-mini-2024-07-18", "gpt-4o-mini-2024-07-18"), ("openai/gpt-4o", "gpt-4o"),
            ("us.anthropic.claude-3-5-sonnet-20240620-v1:0", "claude-3-5-sonnet-20240620"),
            ("models/gemini-2.5-flash", "gemini-2.5-flash"),
            ("Azure/GPT-4o", "gpt-4o"), ("llama3:8", "llama3")
        ]
        for (model, expected) in cases {
            XCTAssertEqual(expected, CountlyAIUtils.normalizedModelKey(model), model)
        }
    }

    /// A Bedrock name is read without its region, and an ARN only from the part after its last "/".
    func test_aBedrockName_isReadWithoutItsRegionOrARN() {
        let prefixes = [
            "us.", "eu.", "apac.", "global.", "arn:aws:bedrock:us-east-1:123456789012:inference-profile/us.",
            "bedrock/arn:aws:bedrock:eu-west-1:123456789012:inference-profile/eu.",
            "arn:aws:bedrock:us-east-1::foundation-model/"
        ]
        for prefix in prefixes {
            let model = prefix + "anthropic.claude-sonnet-4-5-20250929-v1:0"
            XCTAssertEqual("claude-sonnet-4-5-20250929", CountlyAIUtils.normalizedModelKey(model), model)
            XCTAssertEqual("anthropic", CountlyAIUtils.provider(fromModel: model), model)
            XCTAssertEqual([3, 15], rates(model), model)
        }
    }

    /// The Bedrock regions with higher prices name the vendor only, so their models have no price.
    func test_aBedrockRegionWithHigherPrices_namesOnlyTheVendor() {
        for prefix in [
            "jp.", "au.", "in.", "ca.", "us-gov.", "bedrock/jp.",
            "arn:aws-us-gov:bedrock:us-gov-west-1:123456789012:inference-profile/us-gov."
        ] {
            let model = prefix + "anthropic.claude-sonnet-4-5-20250929-v1:0"
            XCTAssertEqual("anthropic", CountlyAIUtils.provider(fromModel: model), model)
            XCTAssertNil(rates(model), model)
        }
    }

    /// An ARN that names no model has no vendor and no price.
    func test_anARNThatNamesNoModel_isUnknown() {
        for model in [
            "arn:aws:bedrock:us-east-1:123456789012:application-inference-profile/a1b2c3d4e5f6",
            "arn:aws:sagemaker:us-east-1:123456789012:endpoint"
        ] {
            XCTAssertNil(CountlyAIUtils.provider(fromModel: model), model)
            XCTAssertNil(rates(model), model)
        }
    }

    /// A Gemini name is read without the vendor prefix "gemini/".
    func test_aGeminiName_isReadWithoutItsVendorPrefix() {
        XCTAssertEqual("gemini-2.5-flash", CountlyAIUtils.normalizedModelKey("gemini/gemini-2.5-flash"))
        XCTAssertEqual("google", CountlyAIUtils.provider(fromModel: "gemini/gemini-2.5-flash"))
        XCTAssertEqual([0.3, 2.5], rates("gemini/gemini-2.5-flash"))
    }

    /// The longest matching price wins, and prices of the developer merge into the table's.
    func test_theLongestMatchingPriceWins_andDeveloperPricesMerge() throws {
        XCTAssertEqual(
            0.15, CountlyAICost.price(ofModel: "gpt-4o-mini-2024-07-18", overrides: [])?.inputPerMillion?.doubleValue)
        XCTAssertEqual(
            2.5, CountlyAICost.price(ofModel: "gpt-4o-2024-11-20", overrides: [])?.inputPerMillion?.doubleValue)
        XCTAssertNil(CountlyAICost.price(ofModel: "unknown-model", overrides: []))

        let contract = CountlyAIModelPrice()
        contract.inputPerMillion = 2.0
        let options = CountlyAIConfig()
        options.setModelPrice(contract, forModel: "gpt-4o")
        let merged = try XCTUnwrap(
            CountlyAICost.price(ofModel: "gpt-4o-2024-11-20", overrides: options.getModelPrices()))
        XCTAssertEqual(2.0, merged.inputPerMillion?.doubleValue)
        XCTAssertEqual(10, merged.outputPerMillion?.doubleValue)
        XCTAssertEqual(1.25, merged.cacheReadPerMillion?.doubleValue)

        let custom = CountlyAIModelPrice()
        custom.outputPerMillion = 4.0
        options.setModelPrice(custom, forModel: "my-model")
        let own = try XCTUnwrap(CountlyAICost.price(ofModel: "my-model-v2", overrides: options.getModelPrices()))
        XCTAssertEqual(0, own.inputPerMillion?.doubleValue)
        XCTAssertEqual(4.0, own.outputPerMillion?.doubleValue)
        XCTAssertNil(own.cacheReadPerMillion)
    }

    /// The dated, numbered and renamed versions of a model cost what the model costs.
    func test_aVersionOfAModel_hasThePriceOfTheModel() {
        let cases: [(String, [Double])] = [
            ("gpt-4o-2024-08-06", [2.5, 10]), ("gemini-2.5-flash-preview-05-20", [0.3, 2.5]),
            ("claude-sonnet-4-5@20250929", [3, 15]),
            ("us.anthropic.claude-sonnet-4-5-20250929-v1:0", [3, 15]), ("claude-sonnet-4-5-v2.1", [3, 15]),
            ("o1-preview", [15, 60]),
            ("gpt-5-codex", [1.25, 10]), ("gpt-5.1-codex-max", [1.25, 10]), ("gpt-5-chat-latest", [1.25, 10]),
            ("gpt-5-search-api-2025-10-14", [1.25, 10]), ("gpt-4o-audio-preview", [2.5, 10]),
            ("gemini-3.1-pro-preview-customtools", [2, 12]),
            ("gemini-2.0-flash-exp", [0.1, 0.4]), ("gemini-2.0-flash-001", [0.1, 0.4]),
            ("command-r-08-2024", [0.15, 0.6]),
            ("OpenAI/GPT-4o-Mini-2024-07-18", [0.15, 0.6])
        ]
        for (model, expected) in cases {
            XCTAssertEqual(expected, rates(model), model)
        }
    }

    /// Another variant can cost many times more or less, so a model that is not in the table has no price until the app
    /// sets one. One or two digits are the next model, not a version.
    func test_aVariantWithoutAPriceOfItsOwn_isNotPricedAsItsShorterName() {
        let models = [
            "o1-mini", "gpt-4o-prod", "gpt-4o-", "gpt-4o2", "gpt-5-32k", "gpt-4.1-2", "gpt-4.1-10", "gpt-4o-2024-08",
            "gpt-4o-123456789",
            "claude-opus-4-1-2", "claude-sonnet-4-5-6@20250929", "openai/", ""
        ]
        for model in models {
            XCTAssertNil(rates(model), model)
            let cost = CountlyAICost.cost(
                ofModel: model, usage: CountlyAIUtils.splitUsage(CountlyAIUsage(input: 5, output: 5)), overrides: [])
            XCTAssertEqual("unpriced_model", cost.priced, model)
            XCTAssertTrue(cost.fields().isEmpty, model)
        }
    }

    /// The name of a model can come from a user of the app or from a server, so a long one that is no version is read
    /// at once.
    func test_aNameWithManyVersions_isReadAtOnce() {
        let read = expectation(description: "the name is read")
        DispatchQueue.global().async {
            XCTAssertNil(
                CountlyAICost.price(
                    ofModel: "gpt-4o" + String(repeating: "-2024-08-06", count: 2000) + "X", overrides: []))
            read.fulfill()
        }
        wait(for: [read], timeout: 60)
    }

    /// The name that matches the most of a model decides between the prices of the app and the table, compared as typed
    /// and without vendor prefix; of two names that match the same, the one the app set first is used.
    func test_theMostExactName_decidesBetweenDeveloperPricesAndTheTable() {
        let cases = [
            PriceCase(model: "gpt-5.3-2026-02-10", own: [("gpt-5.3", [7, 8])], expected: [7, 8]),
            PriceCase(model: "gpt-4o-prod", own: [("gpt-4o", [7, 8])], expected: [7, 8]),
            PriceCase(model: "gpt-5-mini", own: [("gpt-5", [7, 8])], expected: [0.25, 2]),
            PriceCase(model: "gpt-5-mini-2025-08-07", own: [("gpt-5", [7, 8])], expected: [0.25, 2]),
            PriceCase(model: "openai/gpt-5-mini-2025-08-07", own: [("openai/gpt-5", [7, 8])], expected: [0.25, 2]),
            PriceCase(model: "gpt-5-mini-2025-08-07", own: [("gpt-5-mini-2025", [7, 8])], expected: [7, 8]),
            PriceCase(
                model: "gpt-4o-2024-08-06",
                own: [("gpt-4o", [1, 2]), ("gpt-4o-2024", [3, 4]), ("gpt-4o-2024-08-06", [7, 8])], expected: [7, 8]),
            PriceCase(model: "gpt-5.3", own: [("openai/gpt-5.3", [7, 8])], expected: [7, 8]),
            PriceCase(model: "gpt-5.3-2026-02-10", own: [("OpenAI/GPT-5.3", [7, 8])], expected: [7, 8]),
            PriceCase(
                model: "azure/gpt-5.3", own: [("openai/gpt-5.3", [1, 2]), ("azure/gpt-5.3", [7, 8])], expected: [7, 8]),
            PriceCase(
                model: "azure/gpt-5.3-2026-02-10", own: [("openai/gpt-5.3", [1, 2]), ("azure/gpt-5.3", [7, 8])],
                expected: [7, 8]),
            PriceCase(model: "gpt-5.3", own: [("openai/gpt-5.3", [7, 8]), ("azure/gpt-5.3", [1, 2])], expected: [7, 8]),
            PriceCase(model: "gpt-5.3", own: [("azure/gpt-5.3", [7, 8]), ("openai/gpt-5.3", [1, 2])], expected: [7, 8]),
            PriceCase(
                model: "gpt-5.3",
                own: [("azure/gpt-5.3", [5, 6]), ("openai/gpt-5.3", [1, 2]), ("azure/gpt-5.3", [7, 8])],
                expected: [7, 8]),
            PriceCase(model: "My-Model-2", own: [("My-Model", [7, 8])], expected: [7, 8]),
            PriceCase(model: "openai/house-model", own: [("openai/", [7, 8])], expected: [7, 8]),
            PriceCase(model: "gpt-4o-2024-08-06", own: [("openai/", [7, 8])], expected: [2.5, 10]),
            PriceCase(model: "other-model", own: [("openai/", [7, 8])], expected: nil)
        ]
        for row in cases {
            XCTAssertEqual(row.expected, rates(row.model, row.own), "\(row.model) with \(row.own)")
        }
    }

    /// A price is copied when the app sets it, so changing the object later changes no cost.
    func test_aPrice_isCopiedWhenTheAppSetsIt() {
        let price = CountlyAIModelPrice()
        price.inputPerMillion = 2
        let config = CountlyAIConfig()
        config.setModelPrice(price, forModel: "my-model")

        price.inputPerMillion = 100
        price.outputPerMillion = 100

        let cost = CountlyAICost.cost(
            ofModel: "my-model", usage: CountlyAIUtils.splitUsage(CountlyAIUsage(input: 1_000_000, output: 1_000_000)),
            overrides: config.getModelPrices())
        XCTAssertEqual(["cost_input": 2, "cost_output": 0, "cost_total": 2], cost.fields() as NSDictionary)
    }

    /// The rates a price of the app leaves out come from the table, also when its name is a dated, prefixed or
    /// capitalized name of a model of the table, or a variant of it; they are 0 only for a model the table does not
    /// know.
    func test_theRatesADeveloperPriceLeavesOut_comeFromTheTable() {
        let cases = [
            ("openai/gpt-4o", "openai/gpt-4o"), ("openai/gpt-4o", "gpt-4o-2024-11-20"),
            ("gpt-4o-2024-08-06", "gpt-4o-2024-08-06"),
            ("GPT-4o", "gpt-4o"), ("GPT-4o", "GPT-4o"), ("gpt-4o", "gpt-4o-prod"), ("gpt-4o-", "gpt-4o-2024-11-20")
        ]
        let usage = CountlyAIUtils.splitUsage(CountlyAIUsage(input: 1_000_000, output: 1_000_000))
        for (name, model) in cases {
            let cost = CountlyAICost.cost(
                ofModel: model, usage: usage, overrides: config(output: 8, of: name).getModelPrices())
            XCTAssertEqual(
                ["cost_input": 2.5, "cost_output": 8, "cost_total": 10.5], cost.fields() as NSDictionary,
                "\(model) with a price for \(name)")
        }

        let unknown = CountlyAICost.cost(
            ofModel: "gpt-5.3-2026-02-10", usage: usage, overrides: config(output: 8, of: "gpt-5.3").getModelPrices())
        XCTAssertEqual(["cost_input": 0, "cost_output": 8, "cost_total": 8], unknown.fields() as NSDictionary)
    }

    /// The price list holds the 134 models of every Countly SDK, each under the name a lookup reads.
    func test_thePriceList_hasEveryModelUnderTheNameALookupReads() {
        let prices = CountlyAICost.prices()
        XCTAssertEqual(134, prices.count)
        XCTAssertEqual([], prices.keys.filter { CountlyAIUtils.normalizedModelKey($0) != $0 })
    }

    /// A current model has the rates of its vendor: input, output, cache read, cache write and reasoning.
    func test_aCurrentModel_hasItsListedPrice() {
        let cases: [(String, [Double?])] = [
            ("gpt-6.2-sol", [2, 10, 0.1, 2.5, nil]), ("gpt-5.6", [5, 30, 0.5, 6.25, nil]),
            ("o1-pro", [150, 600, nil, nil, nil]),
            ("gpt-4-0613", [30, 60, nil, nil, nil]), ("gpt-4-0125-preview", [10, 30, nil, nil, nil]),
            ("claude-opus-5-6", [4, 20, 0.2, 5, nil]),
            ("claude-opus-5-6-20261201", [4, 20, 0.2, 5, nil]),
            ("us.anthropic.claude-haiku-5-5-v1:0", [0.1, 0.5, 0.01, 0.125, nil]),
            ("gemini-4-carbon", [4, 20, 0.2, nil, 20]), ("gemini/gemini-3.8-flash", [0.75, 3.75, 0.075, nil, 3.75]),
            ("command-r-plus-08-2024", [2.5, 10, nil, nil, nil]), ("command-a-03-2025", [2.5, 10, nil, nil, nil]),
            ("gemini-2.5-flash", [0.3, 2.5, 0.03, nil, 2.5]), ("claude-3-haiku-20240307", [0.25, 1.25, 0.03, 0.3, nil])
        ]
        for (model, expected) in cases {
            let price = CountlyAICost.price(ofModel: model, overrides: [])
            XCTAssertEqual(
                expected,
                [
                    price?.inputPerMillion, price?.outputPerMillion, price?.cacheReadPerMillion,
                    price?.cacheWritePerMillion, price?.reasoningPerMillion
                ].map { $0?.doubleValue }, model)
        }
    }

    /// A model that is not listed yet is not priced as the one before it.
    func test_aModelThatIsNotListedYet_isNotPricedAsTheOneBeforeIt() {
        for model in [
            "claude-opus-5-7", "claude-fable-5-3", "gpt-5.7", "gpt-6-sol-2", "gpt-4-32k",
            "jp.anthropic.claude-opus-5-6-v1:0"
        ] {
            XCTAssertNil(rates(model), model)
        }
    }

    /// The first gpt-4o costs more than the versions after it.
    func test_theFirstGPT4o_hasItsOwnPrice() {
        let usage = CountlyAIUsage(input: 1_000_000, output: 1_000_000)
        usage.cacheRead = 400_000
        for model in ["gpt-4o-2024-05-13", "azure/gpt-4o-2024-05-13"] {
            let cost = CountlyAICost.cost(ofModel: model, usage: CountlyAIUtils.splitUsage(usage), overrides: [])
            assertCosts(["cost_input": 3, "cost_cache_read": 2, "cost_output": 15, "cost_total": 20], cost.fields())
        }
    }
}

/// The parts of a cost: what each kind of token is billed at, and what the marker says when a cost is missing.
extension CountlyAIPriceTests {
    /// Cached input costs the input rate where the vendor gives no discount.
    func test_cachedInput_costsTheInputRateWhereTheVendorGivesNoDiscount() {
        let usage = CountlyAIUsage(input: 1_000_000, output: 0)
        usage.cacheRead = 1_000_000
        for model in ["gpt-5.4-pro", "gpt-5.5-pro"] {
            let cost = CountlyAICost.cost(ofModel: model, usage: CountlyAIUtils.splitUsage(usage), overrides: [])
            assertCosts(["cost_input": 0, "cost_cache_read": 30, "cost_output": 0, "cost_total": 30], cost.fields())
        }
    }

    /// Cost parts bill each token once.
    func test_costParts_billEachTokenOnce() {
        let usage = CountlyAIUsage(input: 1200, output: 310)
        usage.cacheRead = 1024
        let cost = CountlyAICost.cost(
            ofModel: "gpt-4o-mini-2024-07-18", usage: CountlyAIUtils.splitUsage(usage), overrides: [])
        XCTAssertEqual("priced", cost.priced)
        assertCosts(
            [
                "cost_input": 0.0000264, "cost_cache_read": 0.0000768, "cost_output": 0.000186, "cost_total": 0.0002892,
                "cost_cache_saved": 0.0000768
            ], cost.fields())
    }

    /// Cache writes are a part of the input, not an extra.
    func test_cacheWrites_areAPartOfTheInputNotAnExtra() {
        let usage = CountlyAIUsage(input: 10_000, output: 1_000)
        usage.cacheWrite = 8_000
        let cost = CountlyAICost.cost(
            ofModel: "claude-sonnet-4-5", usage: CountlyAIUtils.splitUsage(usage), overrides: [])
        assertCosts(
            ["cost_input": 0.006, "cost_cache_write": 0.03, "cost_output": 0.015, "cost_total": 0.051], cost.fields())
    }

    /// Reasoning has a rate of its own only where the model has one.
    func test_reasoning_hasItsOwnRateOnlyWhereTheModelHasOne() {
        let usage = CountlyAIUsage(input: 1000, output: 1000)
        usage.reasoning = 600
        let gemini = CountlyAICost.cost(
            ofModel: "gemini-2.5-flash", usage: CountlyAIUtils.splitUsage(usage), overrides: [])
        assertCosts(
            ["cost_input": 0.0003, "cost_output": 0.001, "cost_reason": 0.0015, "cost_total": 0.0028], gemini.fields())
        let o3Mini = CountlyAICost.cost(ofModel: "o3-mini", usage: CountlyAIUtils.splitUsage(usage), overrides: [])
        XCTAssertNil(o3Mini.fields()["cost_reason"])
    }

    /// A reasoning rate of 0 is a rate: the app sets it for a model whose reasoning is free.
    func test_aReasoningRateOf0_billsReasoningAt0() {
        let usage = CountlyAIUsage(input: 1_000_000, output: 1_000_000)
        usage.reasoning = 400_000
        let price = CountlyAIModelPrice()
        price.inputPerMillion = 1
        price.outputPerMillion = 2
        price.reasoningPerMillion = 0
        let free = CountlyAIConfig()
        free.setModelPrice(price, forModel: "m")
        let own = CountlyAICost.cost(
            ofModel: "m", usage: CountlyAIUtils.splitUsage(usage), overrides: free.getModelPrices())
        assertCosts(["cost_input": 1, "cost_output": 1.2, "cost_total": 2.2], own.fields())

        let onlyReasoning = CountlyAIModelPrice()
        onlyReasoning.reasoningPerMillion = 0
        let replaced = CountlyAIConfig()
        replaced.setModelPrice(onlyReasoning, forModel: "gemini-2.5-flash")
        let table = CountlyAICost.cost(
            ofModel: "gemini-2.5-flash", usage: CountlyAIUtils.splitUsage(usage), overrides: replaced.getModelPrices())
        assertCosts(["cost_input": 0.3, "cost_output": 1.5, "cost_total": 1.8], table.fields())
    }

    /// Audio and image input tokens have no rate of their own, so they are billed at the text rate, and the fresh input
    /// count still leaves them out.
    func test_audioAndImageInput_isBilledAtTheTextRate() {
        let usage = CountlyAIUsage(input: 100, output: 5)
        usage.cacheRead = 20
        usage.inputAudio = 30
        usage.inputImage = 10
        let split = CountlyAIUtils.splitUsage(usage)
        let cost = CountlyAICost.cost(ofModel: "gpt-4o", usage: split, overrides: [])
        XCTAssertEqual("priced_modality_approx", cost.priced)
        assertCosts(
            [
                "cost_input": 0.0002, "cost_cache_read": 0.000025, "cost_output": 0.00005, "cost_total": 0.000275,
                "cost_cache_saved": 0.000025
            ], cost.fields())
        XCTAssertEqual(40, split.fields()["usage_input_fresh"]?.intValue)
    }

    /// A cost that no number can hold, or a saving of the cache that none can, leaves the call without a price.
    func test_aCostThatNoNumberCanHold_isNoPrice() {
        let price = CountlyAIModelPrice()
        price.inputPerMillion = 1_000_000
        price.cacheReadPerMillion = 0
        let config = CountlyAIConfig()
        config.setModelPrice(price, forModel: "my-model")
        let cases = [
            CostCase(
                input: 1e302, cacheRead: nil, priced: "priced", fields: ["cost_input", "cost_output", "cost_total"]),
            CostCase(input: 1e303, cacheRead: nil, priced: "unpriced_model", fields: []),
            CostCase(
                input: 1e302, cacheRead: 1e302, priced: "priced",
                fields: ["cost_cache_saved", "cost_input", "cost_output", "cost_total"]),
            CostCase(input: 1e303, cacheRead: 1e303, priced: "unpriced_model", fields: [])
        ]
        for row in cases {
            let usage = CountlyAIUsage()
            usage.input = row.input as NSNumber
            usage.output = 0
            usage.cacheRead = row.cacheRead as NSNumber?
            let cost = CountlyAICost.cost(
                ofModel: "my-model", usage: CountlyAIUtils.splitUsage(usage), overrides: config.getModelPrices())
            XCTAssertEqual(row.priced, cost.priced, "\(row)")
            XCTAssertEqual(row.fields, cost.fields().keys.sorted(), "\(row)")
        }
    }

    /// The cost marker says why a cost is missing.
    func test_theCostMarker_saysWhyACostIsMissing() {
        let five = CountlyAIUsage(input: 5, output: 5)
        XCTAssertEqual(
            "no_usage",
            CountlyAICost.cost(ofModel: "gpt-4o", usage: CountlyAIUtils.splitUsage(CountlyAIUsage()), overrides: [])
                .priced)
        XCTAssertEqual(
            "unpriced_model",
            CountlyAICost.cost(ofModel: nil, usage: CountlyAIUtils.splitUsage(five), overrides: []).priced)
        XCTAssertEqual(
            "unpriced_model",
            CountlyAICost.cost(ofModel: "my-model", usage: CountlyAIUtils.splitUsage(five), overrides: []).priced)
        let audio = CountlyAIUsage(input: 50, output: 5)
        audio.inputAudio = 20
        XCTAssertEqual(
            "priced_modality_approx",
            CountlyAICost.cost(ofModel: "gpt-4o", usage: CountlyAIUtils.splitUsage(audio), overrides: []).priced)
        XCTAssertTrue(
            CountlyAICost.cost(ofModel: "gpt-4o", usage: CountlyAIUtils.splitUsage(CountlyAIUsage()), overrides: [])
                .fields().isEmpty)
    }

    /// The input and output rate a model is priced with, after the app set the prices in their order, or nil without a
    /// price.
    private func rates(_ model: String, _ own: [(String, [Double])] = []) -> [Double]? {
        let config = CountlyAIConfig()
        for (name, rates) in own {
            let price = CountlyAIModelPrice()
            price.inputPerMillion = NSNumber(value: rates[0])
            price.outputPerMillion = NSNumber(value: rates[1])
            config.setModelPrice(price, forModel: name)
        }
        guard let price = CountlyAICost.price(ofModel: model, overrides: config.getModelPrices()) else { return nil }
        return [price.inputPerMillion?.doubleValue ?? -1, price.outputPerMillion?.doubleValue ?? -1]
    }

    /// The options of an app that set only the output rate of one model.
    private func config(output: NSNumber, of model: String) -> CountlyAIConfig {
        let price = CountlyAIModelPrice()
        price.outputPerMillion = output
        let config = CountlyAIConfig()
        config.setModelPrice(price, forModel: model)
        return config
    }
}
