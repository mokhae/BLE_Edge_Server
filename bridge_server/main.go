package main

import (
	"encoding/json"
	"fmt"
	"log"
	"math/rand"
	"os"
	"os/signal"
	"strings"
	"sync"
	"syscall"
	"time"

	"ble_edge/bridge_server/sparkplug"

	mqtt "github.com/eclipse/paho.mqtt.golang"
	"github.com/joho/godotenv"
	"google.golang.org/protobuf/proto"
)

// Common Output Protocol
type CommonPayload struct {
	DeviceID   string      `json:"device_id"`
	DeviceName string      `json:"device_name"` // Derived or static
	Timestamp  int64       `json:"timestamp"`
	DataGroups []DataGroup `json:"data_groups"`
}

type DataGroup struct {
	Category string `json:"category"`
	Items    []Item `json:"items"`
}

type Item struct {
	Name  string      `json:"name"`
	Value interface{} `json:"value"`
	Unit  string      `json:"unit"`
}

// Global MQTT Client
var parsedClient mqtt.Client

// Active Subscriptions
var activeSubs = make(map[string]bool)
var subMutex sync.RWMutex

func main() {
	// Load .env
	if err := godotenv.Load(); err != nil {
		log.Println("No .env file found, using defaults")
	}

	// 1. MQTT Setup
	opts := mqtt.NewClientOptions()
	broker := os.Getenv("MQTT_BROKER")
	if broker == "" {
		broker = "tcp://broker.emqx.io:1883" // Default public broker
	}
	opts.AddBroker(broker)
	opts.SetClientID("go_bridge_server")
	opts.SetDefaultPublishHandler(messagePubHandler)
	opts.OnConnect = connectHandler
	opts.OnConnectionLost = connectLostHandler

	client := mqtt.NewClient(opts)
	if token := client.Connect(); token.Wait() && token.Error() != nil {
		panic(token.Error())
	}
	parsedClient = client

	// 2. Subscribe
	subscribeToTopics(client)

	// 3. Start Dummy Data Generator
	go generateDummyData(client)

	fmt.Println("Bridge Server Started. Press Ctrl+C to exit.")

	// Keep alive
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGINT, syscall.SIGTERM)
	<-sig
}

func subscribeToTopics(client mqtt.Client) {
	// Legacy Device JSON
	client.Subscribe("raw/json/+", 0, handleLegacy)
	// Sparkplug B Device
	client.Subscribe("spBv1.0/+/DDATA/Node/+", 0, handleSparkplug)
	// Control Topic
	client.Subscribe("app/control/+", 0, handleControl)
	fmt.Println("Subscribed to raw/json/+, spBv1.0/+/DDATA/Node/+, and app/control/+")
}

var messagePubHandler mqtt.MessageHandler = func(client mqtt.Client, msg mqtt.Message) {
	fmt.Printf("Received message: %s from topic: %s\n", msg.Payload(), msg.Topic())
}

var connectHandler mqtt.OnConnectHandler = func(client mqtt.Client) {
	fmt.Println("Connected to MQTT Broker")
}

var connectLostHandler mqtt.ConnectionLostHandler = func(client mqtt.Client, err error) {
	fmt.Printf("Connection lost: %v\n", err)
}

// --- Handlers ---

// handleLegacy handles simple JSON: {"temp": 25.5, "humidity": 60}
func handleLegacy(client mqtt.Client, msg mqtt.Message) {
	topicParts := strings.Split(msg.Topic(), "/")
	deviceID := topicParts[len(topicParts)-1] // raw/json/{deviceID}

	var rawMap map[string]interface{}
	if err := json.Unmarshal(msg.Payload(), &rawMap); err != nil {
		log.Printf("Error parsing legacy JSON: %v", err)
		return
	}

	// Normalize
	out := CommonPayload{
		DeviceID:   deviceID,
		DeviceName: "Legacy Device " + deviceID,
		Timestamp:  time.Now().Unix(),
		DataGroups: []DataGroup{},
	}

	// Group everything under "General" for legacy
	generalGroup := DataGroup{Category: "General", Items: []Item{}}

	for k, v := range rawMap {
		unit := ""
		if strings.Contains(strings.ToLower(k), "temp") {
			unit = "°C"
		} else if strings.Contains(strings.ToLower(k), "hum") {
			unit = "%"
		}
		generalGroup.Items = append(generalGroup.Items, Item{Name: k, Value: v, Unit: unit})
	}
	out.DataGroups = append(out.DataGroups, generalGroup)

	publishNormalized(client, deviceID, out)
}

// handleSparkplug handles Protobuf payload
func handleSparkplug(client mqtt.Client, msg mqtt.Message) {
	// Topic: spBv1.0/Group/DDATA/Node/{deviceID}
	topicParts := strings.Split(msg.Topic(), "/")
	deviceID := topicParts[len(topicParts)-1]

	payload := &sparkplug.Payload{}
	if err := proto.Unmarshal(msg.Payload(), payload); err != nil {
		log.Printf("Error unmarshaling SparkplugB: %v", err)
		return
	}

	// Optimize: Check if anyone is listening BEFORE heavy processing?
	// However, user requirement says "convert then publish".
	// But efficiently, we should check first.
	// Let's stick to checking at publish time or check here to save CPU.
	// Checking here is better.
	subMutex.RLock()
	isActive := activeSubs[deviceID]
	subMutex.RUnlock()

	if !isActive {
		// Optimization: Don't process if no one is watching
		return
	}

	// Normalize
	out := CommonPayload{
		DeviceID:   deviceID,
		DeviceName: "Smart Device " + deviceID,
		Timestamp:  int64(payload.GetTimestamp()), // Simplification
		DataGroups: []DataGroup{},
	}

	// Map to hold groups temporarily
	groups := make(map[string][]Item)

	for _, metric := range payload.Metrics {
		name := metric.GetName()
		category := "General"
		itemName := name

		// Split "Category/Name"
		if strings.Contains(name, "/") {
			parts := strings.SplitN(name, "/", 2)
			category = parts[0]
			itemName = parts[1]
		}

		// Extract Value
		var val interface{}
		unit := ""

		switch v := metric.Value.(type) {
		case *sparkplug.Metric_FloatValue:
			val = v.FloatValue
		case *sparkplug.Metric_DoubleValue:
			val = v.DoubleValue
		case *sparkplug.Metric_IntValue:
			val = v.IntValue
		case *sparkplug.Metric_LongValue:
			val = v.LongValue
		case *sparkplug.Metric_StringValue:
			val = v.StringValue
		}

		// Guess Unit
		if strings.Contains(strings.ToLower(itemName), "temp") {
			unit = "°C"
		}

		item := Item{Name: itemName, Value: val, Unit: unit}
		groups[category] = append(groups[category], item)
	}

	// Convert map to slice
	for cat, items := range groups {
		out.DataGroups = append(out.DataGroups, DataGroup{Category: cat, Items: items})
	}

	publishNormalized(client, deviceID, out)
}

// handleControl handles app start/stop commands
func handleControl(client mqtt.Client, msg mqtt.Message) {
	// app/control/{deviceID}
	parts := strings.Split(msg.Topic(), "/")
	deviceID := parts[len(parts)-1]

	var controlMsg map[string]string
	if err := json.Unmarshal(msg.Payload(), &controlMsg); err != nil {
		log.Printf("Error parsing control msg: %v", err)
		return
	}

	command := controlMsg["command"]
	subMutex.Lock()
	if command == "start" {
		activeSubs[deviceID] = true
		fmt.Printf("Started stream for %s\n", deviceID)
	} else if command == "stop" {
		delete(activeSubs, deviceID)
		fmt.Printf("Stopped stream for %s\n", deviceID)
	}
	subMutex.Unlock()
}

func publishNormalized(client mqtt.Client, deviceID string, payload CommonPayload) {
	bytes, _ := json.Marshal(payload)
	topic := fmt.Sprintf("app/view/%s", deviceID)
	token := client.Publish(topic, 0, false, bytes)
	token.Wait()
	fmt.Printf("Republished to %s: %s\n", topic, string(bytes))
}

// --- Dummy Generator ---

func generateDummyData(client mqtt.Client) {
	deviceID := "BEACON_001"
	topic := fmt.Sprintf("spBv1.0/SparkplugB/DDATA/Node/%s", deviceID)

	for {
		// Create dummy Sparkplug Payload
		ts := uint64(time.Now().UnixMilli())

		tempVal := float32(20.0 + rand.Float64()*10.0) // 20-30
		pressureVal := uint32(100 + rand.Intn(20))

		tempName := "Temperature/Nozzle"
		pressureName := "Pressure/Valve"

		// Note: In real Sparkplug, you'd set datatype, etc.
		metrics := []*sparkplug.Metric{
			{
				Name:      tempName,
				Timestamp: ts,
				Value:     &sparkplug.Metric_FloatValue{FloatValue: tempVal},
			},
			{
				Name:      pressureName,
				Timestamp: ts,
				Value:     &sparkplug.Metric_IntValue{IntValue: pressureVal},
			},
		}

		payload := &sparkplug.Payload{
			Timestamp: ts,
			Metrics:   metrics,
		}

		outBytes, _ := proto.Marshal(payload)
		client.Publish(topic, 0, false, outBytes) // Self-publish

		fmt.Printf("Generated Dummy Sparkplug Data for %s\n", deviceID)

		time.Sleep(5 * time.Second)
	}
}
