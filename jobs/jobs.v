// Package jobs: the worker side of the PostgreSQL job queue (store.Jobs): handlers, leases,
// retries and dead letters (#59). The request budget lives in riot.Limiter (#60).
// See docs/architecture.md.
module jobs
