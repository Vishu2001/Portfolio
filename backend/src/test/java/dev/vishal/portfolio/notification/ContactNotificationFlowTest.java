package dev.vishal.portfolio.notification;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.time.Instant;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.context.annotation.Import;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;

import dev.vishal.portfolio.TestcontainersConfiguration;

/**
 * The whole asynchronous path with real infrastructure:
 * POST /api/contact → MySQL → Kafka "contact.received" → listener → SMTP → Mailpit inbox.
 */
@Import(TestcontainersConfiguration.class)
@SpringBootTest(properties = "app.rate-limit.contact.max-requests=1000") // this test is about Kafka, not rate limiting
@AutoConfigureMockMvc
class ContactNotificationFlowTest {

    @Autowired
    MockMvc mvc;

    @Value("${test.mailpit.api}")
    String mailpit;

    private final HttpClient http = HttpClient.newHttpClient();

    @Test
    void contactMessageEndsUpAsAnEmailInTheInbox() throws Exception {
        mvc.perform(post("/api/contact")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"name": "Kafka Tester", "email": "tester@example.com", "message": "Does the email arrive?"}
                                """))
                .andExpect(status().isAccepted()); // returns before the email is sent

        // The email is sent in the background, so poll the inbox (up to 30 s)
        String inbox = "";
        Instant deadline = Instant.now().plus(Duration.ofSeconds(30));
        while (Instant.now().isBefore(deadline)) {
            inbox = http.send(HttpRequest.newBuilder(URI.create(mailpit + "/api/v1/search?query=subject:%22Kafka%20Tester%22")).build(),
                    HttpResponse.BodyHandlers.ofString()).body();
            if (inbox.contains("New portfolio message from Kafka Tester")) {
                break;
            }
            Thread.sleep(500);
        }

        assertThat(inbox)
                .contains("New portfolio message from Kafka Tester")
                .contains("vishal@portfolio.local")      // To: the site owner
                .contains("tester@example.com");         // Reply-To: the visitor
    }
}
