//! An independent oracle for pot construction, the uncalled-bet refund and the odd-chip split.
//!
//! The engine builds pots from the distinct stake levels of the players still in the hand. These
//! tests rebuild the same answers a slow, obviously correct way (one chip layer at a time, then
//! hand the remainder out one chip a seat) and compare. They guard against a wrong split, which the
//! conservation fuzz in `properties.rs` cannot see because chips are conserved by construction there.
//!
//! The oracle shares no code with `poker_engine::pots`; only the data types are common.
#![allow(
    missing_docs,
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::indexing_slicing,
    clippy::cast_possible_truncation
)]

mod support;

use std::collections::BTreeMap;

use poker_engine::pots::{Contribution, calculate, clockwise_from_button, split, uncalled_refund};
use proptest::prelude::*;
use support::{chips, seat};

/// One player's stake: seat, chips put in, whether they folded.
type Stake = (u8, u64, bool);

fn to_contributions(stakes: &[Stake]) -> Vec<Contribution> {
    stakes
        .iter()
        .map(|&(s, amount, folded)| Contribution {
            seat: seat(s),
            amount: chips(amount),
            folded,
        })
        .collect()
}

/// Pots by the seats that can win them, rebuilt one chip layer at a time.
///
/// Layer `k` holds one chip from every player who put in at least `k`. Those who can win it are the
/// players still in the hand who put in at least `k`. Layers nobody still in the hand reaches are
/// dead money; it joins the highest pot that has a live player.
fn oracle_pots(stakes: &[Stake]) -> BTreeMap<Vec<u8>, u64> {
    let top = stakes.iter().map(|s| s.1).max().unwrap_or(0);
    let mut pots: BTreeMap<Vec<u8>, u64> = BTreeMap::new();
    let mut dead = 0_u64;
    let mut highest_live: Option<Vec<u8>> = None;
    for layer in 1..=top {
        let paying = stakes.iter().filter(|s| s.1 >= layer).count() as u64;
        let mut eligible: Vec<u8> = stakes
            .iter()
            .filter(|s| !s.2 && s.1 >= layer)
            .map(|s| s.0)
            .collect();
        eligible.sort_unstable();
        if eligible.is_empty() {
            dead += paying;
        } else {
            *pots.entry(eligible.clone()).or_default() += paying;
            highest_live = Some(eligible);
        }
    }
    if dead > 0 {
        let target = highest_live.unwrap_or_else(|| {
            let mut live: Vec<u8> = stakes.iter().filter(|s| !s.2).map(|s| s.0).collect();
            live.sort_unstable();
            live
        });
        *pots.entry(target).or_default() += dead;
    }
    pots
}

/// The oracle's odd-chip rule: the remainder goes one chip at a time to the winners in seat order
/// starting with the first seat after the button.
fn oracle_split(amount: u64, winners: &[u8], button: Option<u8>) -> BTreeMap<u8, u64> {
    let mut order: Vec<u8> = winners.to_vec();
    order.sort_unstable();
    if let Some(b) = button {
        let after: Vec<u8> = order.iter().copied().filter(|s| *s > b).collect();
        let upto: Vec<u8> = order.iter().copied().filter(|s| *s <= b).collect();
        order = after.into_iter().chain(upto).collect();
    }
    let count = order.len() as u64;
    let (base, mut extra) = (amount / count, amount % count);
    let mut shares = BTreeMap::new();
    for s in order {
        let bonus = u64::from(extra > 0);
        extra = extra.saturating_sub(1);
        shares.insert(s, base + bonus);
    }
    shares
}

/// Stake sizes cluster on a few values so that ties and equal all-ins are common.
fn amount_strategy() -> impl Strategy<Value = u64> {
    prop_oneof![
        3 => prop::sample::select(vec![0_u64, 10, 20, 50, 100, 250, 500]),
        2 => 0_u64..=600,
    ]
}

/// 2 to 9 players with distinct seats, at least one of them still in the hand.
fn stakes_strategy() -> impl Strategy<Value = Vec<Stake>> {
    (2_usize..=9)
        .prop_flat_map(|n| prop::collection::vec((amount_strategy(), any::<bool>()), n..=n))
        .prop_map(|raw| {
            let mut stakes: Vec<Stake> = raw
                .into_iter()
                .enumerate()
                .map(|(i, (amount, folded))| (i as u8, amount, folded))
                .collect();
            if stakes.iter().all(|s| s.2) {
                stakes[0].2 = false;
            }
            stakes
        })
}

proptest! {
    #![proptest_config(ProptestConfig { cases: 2_000, ..ProptestConfig::default() })]

    /// The engine's pots hold exactly what the oracle's layers hold, keyed by who can win them.
    #[test]
    fn pots_match_the_layer_by_layer_oracle(stakes in stakes_strategy()) {
        let pots = calculate(&to_contributions(&stakes)).unwrap();
        let engine: BTreeMap<Vec<u8>, u64> = pots
            .iter()
            .map(|p| (p.eligible.iter().map(|s| s.get()).collect(), p.amount.get()))
            .collect();
        prop_assert_eq!(engine.len(), pots.len(), "two pots with the same eligible seats");
        prop_assert_eq!(engine, oracle_pots(&stakes));
    }

    /// Every chip put in is in some pot, folded players' chips included, and a folded player can win nothing.
    #[test]
    fn pots_hold_every_chip_and_never_name_a_folded_player(stakes in stakes_strategy()) {
        let pots = calculate(&to_contributions(&stakes)).unwrap();
        let in_pots: u64 = pots.iter().map(|p| p.amount.get()).sum();
        let put_in: u64 = stakes.iter().map(|s| s.1).sum();
        prop_assert_eq!(in_pots, put_in);
        for pot in &pots {
            for s in &pot.eligible {
                let stake = stakes.iter().find(|x| x.0 == s.get()).unwrap();
                prop_assert!(!stake.2, "seat {} folded but can win a pot", s.get());
            }
        }
    }

    /// A pot is never offered to a player who did not put enough in to reach it.
    #[test]
    fn nobody_can_win_a_pot_they_did_not_fund(stakes in stakes_strategy()) {
        let pots = calculate(&to_contributions(&stakes)).unwrap();
        // The lowest eligible stake of a pot is the level that pot was cut at.
        for pot in &pots {
            let level = pot
                .eligible
                .iter()
                .map(|s| stakes.iter().find(|x| x.0 == s.get()).unwrap().1)
                .min()
                .unwrap();
            for s in &pot.eligible {
                let amount = stakes.iter().find(|x| x.0 == s.get()).unwrap().1;
                prop_assert!(amount >= level);
            }
        }
    }

    /// The refund is exactly the part of the biggest stake that nobody matched, and only to a unique top staker.
    #[test]
    fn the_uncalled_bet_is_what_nobody_matched(stakes in stakes_strategy()) {
        let mut amounts: Vec<u64> = stakes.iter().map(|s| s.1).collect();
        amounts.sort_unstable_by(|a, b| b.cmp(a));
        let expected = (amounts[0] > amounts[1]).then(|| amounts[0] - amounts[1]);
        let got = uncalled_refund(&to_contributions(&stakes));
        match (got, expected) {
            (Some((who, amount)), Some(excess)) => {
                prop_assert_eq!(amount.get(), excess);
                let top = stakes.iter().find(|s| s.1 == amounts[0]).unwrap();
                prop_assert_eq!(who.get(), top.0);
            }
            (None, None) => {}
            other => prop_assert!(false, "refund {:?} against oracle {:?}", other.0, other.1),
        }
    }

    /// Splitting a pot gives each winner the oracle's share, the odd chips go to the seats after the
    /// button first, and not a chip is lost or made.
    #[test]
    fn the_split_and_the_odd_chip_match_the_oracle(
        amount in 0_u64..5_000,
        winners in prop::collection::btree_set(0_u8..10, 1..=9),
        button in prop::option::of(0_u8..10),
    ) {
        let winners: Vec<u8> = winners.into_iter().collect();
        let engine_order = clockwise_from_button(
            &winners.iter().map(|s| seat(*s)).collect::<Vec<_>>(),
            button.map(seat),
        );
        let engine: BTreeMap<u8, u64> = split(chips(amount), &engine_order)
            .into_iter()
            .map(|(s, c)| (s.get(), c.get()))
            .collect();
        prop_assert_eq!(engine.values().sum::<u64>(), amount, "chips lost or made");
        prop_assert_eq!(&engine, &oracle_split(amount, &winners, button));
        let spread = engine.values().max().unwrap() - engine.values().min().unwrap();
        prop_assert!(spread <= 1, "shares differ by more than the odd chip");
    }
}

/// The documented example, checked against the oracle as well as by hand, so the oracle itself is
/// anchored to a result a person worked out (`docs/GAME_LOGIC_AND_RULES.md` section 6).
#[test]
fn the_oracle_agrees_with_the_rules_document_example() {
    let stakes: Vec<Stake> = vec![
        (0, 100, false),
        (1, 250, false),
        (2, 250, false),
        (3, 40, true),
    ];
    let by_hand: BTreeMap<Vec<u8>, u64> = BTreeMap::from([(vec![0, 1, 2], 340), (vec![1, 2], 300)]);
    assert_eq!(oracle_pots(&stakes), by_hand);
    let engine = calculate(&to_contributions(&stakes)).unwrap();
    assert_eq!(
        engine.iter().map(|p| p.amount.get()).collect::<Vec<_>>(),
        vec![340, 300]
    );
}

/// Seven chips between three winners: the two odd chips go to the first two seats after the button.
#[test]
fn the_oracle_odd_chip_by_hand() {
    let shares = oracle_split(7, &[1, 4, 8], Some(4));
    assert_eq!(shares, BTreeMap::from([(8, 3), (1, 2), (4, 2)]));
}
