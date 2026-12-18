---
paths:
  - "**/*.java"
  - "**/*.kt"
  - "**/pom.xml"
  - "**/build.gradle*"
---

# Java / Kotlin / Spring Boot

## Architecture
- Keep clean architecture boundaries: controllers -> services -> repositories. No business logic in controllers or entities.
- Constructor injection only; depend on interfaces, not concrete implementations.
- Use DTOs at API boundaries; never expose JPA entities directly.
- Keep classes and methods small and single-purpose.

## Spring Boot
- Use constructor injection and `@ConfigurationProperties` for typed configuration; never hardcode secrets or environment-specific URLs.
- Validate input at the boundary (`jakarta.validation`) and return consistent errors via `@ControllerAdvice`.
- Use `@Transactional` deliberately on service methods; set `readOnly = true` for read paths where appropriate.
- Avoid N+1 queries and `FetchType.EAGER` on collections.
- Keep profiles (`application-local.yml`, etc.) clean and free of credentials.

## Testing & Quality
- Write meaningful unit tests with JUnit 5 and Mockito: one behavior per test, descriptive names (`should...When...`).
- Use `@WebMvcTest`, `@DataJpaTest`, and Testcontainers for slice and integration tests where they fit.
- Add tests for every bug fix and new behavior; respect the project's JaCoCo coverage threshold.
- Satisfy SonarQube quality gates: no new code smells, no duplicated blocks, no ignored return values.
- Run `mvn test` or `./gradlew test` (plus configured linters) before finishing.
