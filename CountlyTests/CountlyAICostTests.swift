//
//  CountlyAICostTests.swift
//  CountlyTests
//
//  This code is provided under the MIT License.
//
//  Please visit www.count.ly for more information.
//

import XCTest
@testable import Countly

/// The usage and cost rules of AI observability: the token parts of a usage, what each kind of token is billed at, and
/// what the marker says when a cost is missing. Ports of the cost tests of the other Countly SDKs.
class CountlyAICostTests: XCTestCase {
    /// The input tokens of a call, those of them read from the cache, and the marker and the fields of its cost.
    private struct CostCase {
        let input: Double
        let cacheRead: Double?
        let priced: String
        let fields: [String]
    }

    /// Token parts never add up to more than their total: each part is cut to what the earlier ones left.
    func test_usageParts_neverAddUpToMoreThanTheirTotal() {
        let usage = CountlyAIUsage(input: 100, output: 10)
        usage.cacheRead = 80
        usage.cacheWrite = 30
        usage.reasoning = 4
        usage.outputAudio = 9
        let split = CountlyAIUtils.splitUsage(usage)
        XCTAssertEqual([
            "usage_input": 100,
            "usage_input_fresh": 0,
            "usage_cache_read": 80,
            "usage_cache_write": 20,
            "usage_output": 10,
            "usage_reasoning": 4,
            "usage_output_audio": 6,
            "usage_output_text": 0,
            "usage_total": 110
        ], split.fields() as NSDictionary)
        XCTAssertTrue(split.clamped)

        let whole = CountlyAIUsage(input: 10, output: 5)
        whole.cacheRead = 0
        let wholeSplit = CountlyAIUtils.splitUsage(whole)
        XCTAssertEqual(
            ["usage_input": 10, "usage_input_fresh": 10, "usage_cache_read": 0, "usage_output": 5, "usage_total": 15],
            wholeSplit.fields() as NSDictionary)
        XCTAssertFalse(wholeSplit.clamped)
        XCTAssertEqual(0, wholeSplit.part("reasoning"))

        XCTAssertFalse(CountlyAIUtils.splitUsage(CountlyAIUsage()).reported)
        XCTAssertFalse(CountlyAIUtils.splitUsage(nil).reported)
        let impossible = CountlyAIUsage()
        impossible.input = NSNumber(value: Double.infinity)
        impossible.output = -1
        XCTAssertFalse(CountlyAIUtils.splitUsage(impossible).reported)
    }

    /// Without an output count the output, its parts and its cost are left out, and the input is priced.
    func test_aMissingOutputCount_leavesOutItsPartsAndItsCostAndPricesTheInput() {
        let usage = CountlyAIUsage()
        usage.input = 1000
        usage.cacheRead = 400
        usage.reasoning = 7
        usage.outputAudio = 3
        let split = CountlyAIUtils.splitUsage(usage)
        XCTAssertEqual(
            ["usage_input": 1000, "usage_input_fresh": 600, "usage_cache_read": 400, "usage_total": 1000],
            split.fields() as NSDictionary)
        XCTAssertTrue(split.reported)
        XCTAssertFalse(split.clamped)

        let cost = CountlyAICost.cost(ofModel: "gpt-4o", usage: split, overrides: [])
        XCTAssertEqual("priced", cost.priced)
        assertCosts(
            ["cost_input": 0.0015, "cost_cache_read": 0.0005, "cost_total": 0.002, "cost_cache_saved": 0.0005],
            cost.fields())
    }

    /// Without an input count the call has no cost, whether its model has a price or not.
    func test_aMissingInputCount_leavesTheCallWithoutACost() {
        let usage = CountlyAIUsage()
        usage.output = 50
        usage.reasoning = 20
        usage.cacheRead = 5
        usage.inputAudio = 4
        let split = CountlyAIUtils.splitUsage(usage)
        XCTAssertEqual(
            ["usage_output": 50, "usage_reasoning": 20, "usage_output_text": 30, "usage_total": 50],
            split.fields() as NSDictionary)
        XCTAssertTrue(split.reported)
        XCTAssertFalse(split.clamped)

        for model in ["gpt-4o", "no-such-model"] {
            let cost = CountlyAICost.cost(ofModel: model, usage: split, overrides: [])
            XCTAssertEqual("no_usage", cost.priced, model)
            XCTAssertTrue(cost.fields().isEmpty, model)
        }
    }

    /// A reported count of 0 is a count.
    func test_aReportedCountOf0_isACount() {
        let split = CountlyAIUtils.splitUsage(CountlyAIUsage(input: 10, output: 0))
        XCTAssertEqual(
            ["usage_input": 10, "usage_input_fresh": 10, "usage_output": 0, "usage_total": 10],
            split.fields() as NSDictionary)
        let cost = CountlyAICost.cost(ofModel: "gpt-4o", usage: split, overrides: [])
        assertCosts(["cost_input": 0.000025, "cost_output": 0, "cost_total": 0.000025], cost.fields())
    }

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
}
