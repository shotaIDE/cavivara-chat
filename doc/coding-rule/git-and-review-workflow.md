# Git and review workflow

## Update branches by merging

When a branch falls behind `main`, bring `main` in by merging it.

```bash
git merge origin/main
```

**Do not rebase.** Rewriting the history of a shared branch breaks the line mapping of review comments already posted on the pull request, and makes the branch diverge from checkouts in other working environments. Merge commits remaining in the history are acceptable.

Use the following command to check whether a branch is behind. If it is, bring `main` in without waiting to be asked.

```bash
git rev-list --count <branch>..origin/main
```

Leave branches of already merged pull requests alone, so that no unnecessary merge commit is created.

## Split fixes into one branch and one pull request each

When a single investigation finds several defects, do not combine them into one pull request. Split them into one branch and one pull request per defect, and branch each one off `main` independently rather than stacking it on a previous fix.

This allows each fix to be reviewed on its own, and lets only the ones whose premise turns out to be wrong be dropped. When several fixes are combined, a problem with one of them blocks all of them.

After splitting, state the following in the pull request description.

- The merge order that minimizes conflicts
- Whether the same groundwork (such as a seam for testing) was duplicated across independent branches. Even when the content is identical, it can cause an add/add conflict when merging

## Keep addressing review findings until none remain

Repeat "fix, push, reply, request another review" until no findings remain. Do not stop after one round. As the code changes with each fix, some findings only appear in the second round or later.

Judge convergence by the **number of unresolved findings**, not by the verdict shown in the review summary.

- A verdict asking for human assessment can appear even with zero unresolved findings. Such a verdict is advice awaiting a judgement call, so verify whether it actually holds, then decide to either address it or leave it. When leaving it, record the reasoning as a comment on the pull request
- Mark review threads as resolved once they have been addressed. Leaving them open keeps the unresolved count from going down

### How to request another review from Copilot

An automatic review runs only when the pull request is created; it is not re-run on every push. Request another review explicitly.

Passing `reviewers: ["Copilot"]` to the REST API `POST /repos/{owner}/{repo}/pulls/{number}/requested_reviewers` returns 200 but does not actually register the reviewer. Use the GraphQL `requestReviews` mutation and pass the node ID of the Copilot bot as `botIds`.

```graphql
mutation ($id: ID!, $bot: ID!) {
  requestReviews(input: { pullRequestId: $id, botIds: [$bot], union: true }) {
    pullRequest {
      number
    }
  }
}
```

The bot node ID can be obtained from the author (`copilot-pull-request-reviewer`) of an existing review on the pull request.
