package dev.vishal.portfolio.contact.event;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.autoconfigure.condition.ConditionalOnProperty;
import org.springframework.kafka.core.KafkaTemplate;
import org.springframework.stereotype.Component;

/**
 * Sends the event to Kafka asynchronously: send() returns immediately and the result
 * arrives later in whenComplete(). The HTTP request never waits for the broker.
 *
 * Fail-open, like the Redis rate limiter: if Kafka is down the message is still saved in
 * MySQL (nothing is lost), only the email notification is skipped and logged.
 */
@Component
@ConditionalOnProperty(name = "app.kafka.enabled", havingValue = "true")
public class KafkaContactEventPublisher implements ContactEventPublisher {

    private static final Logger log = LoggerFactory.getLogger(KafkaContactEventPublisher.class);

    private final KafkaTemplate<String, ContactReceivedEvent> kafka;

    public KafkaContactEventPublisher(KafkaTemplate<String, ContactReceivedEvent> kafka) {
        this.kafka = kafka;
    }

    @Override
    public void publish(ContactReceivedEvent event) {
        try {
            // Key = message id: all events for one message go to the same partition (keeps order)
            kafka.send(ContactEvents.TOPIC, event.id().toString(), event)
                    .whenComplete((result, error) -> {
                        if (error != null) {
                            log.warn("Could not publish contact event {}: {}", event.id(), error.getMessage());
                        } else {
                            log.info("Published contact event {} to {}-{}@{}", event.id(),
                                    result.getRecordMetadata().topic(),
                                    result.getRecordMetadata().partition(),
                                    result.getRecordMetadata().offset());
                        }
                    });
        } catch (RuntimeException e) {
            // send() itself can throw, e.g. when broker metadata can't be fetched within max.block.ms
            log.warn("Could not publish contact event {}: {}", event.id(), e.getMessage());
        }
    }
}
